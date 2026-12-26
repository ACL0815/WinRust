# Windows PowerShell 5.1. Use the actual mod with a disposable profile and theme key.
param([ValidateSet('en','de')][string]$Language = 'en', [string]$Screenshots)
$ErrorActionPreference = 'Stop'
$original = $env:APPDATA
$local = $env:LOCALAPPDATA
$data = $env:ProgramData
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("WinRust-ADM-" + [Guid]::NewGuid().ToString('N'))
$key = 'Software\' + (Split-Path $sandbox -Leaf)
$src = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\mods\auto-dark-mode.txt'))
$personalize = 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
if (!$src.Contains($personalize)) { throw 'Missing theme key substitution' }
$src = $src.Replace($personalize, $key).Replace('new IntPtr(0xffff)', 'IntPtr.Zero')
$src = $src.Replace('tray.Visible = true;', 'tray.Visible = false;')
Add-Type -TypeDefinition $src -ReferencedAssemblies PresentationFramework,PresentationCore,WindowsBase,System.Xaml,System.Xml,System.Drawing,System.Windows.Forms

function Assert-Mode($ok, $label) {
    if (!$ok) { throw "Failed: $label" }
    Write-Output "PASS $label"
}
function Get-Schedule([string]$iso) {
    [WinRustDarkMode+Schedule]::new($plan, [DateTimeOffset]::Parse($iso).UtcDateTime, $zone)
}
function Invoke-Action($method, [object[]]$values = @()) {
    [WinRustDarkMode].GetMethod($method, [Reflection.BindingFlags]'NonPublic,Instance').Invoke($app, $values)
}
function Get-Field($field) { [WinRustDarkMode].GetField($field,'NonPublic,Instance').GetValue($app) }
function Test-Values([int]$apps,[int]$system) {
    ($reg.GetValue('AppsUseLightTheme') -eq $apps) -and ($reg.GetValue('SystemUsesLightTheme') -eq $system)
}
function Invoke-Button($name) {
    $dialog.FindName($name).RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}
function Save-Example {
    if (!$Screenshots) { return }
    $root = $dialog.Content
    $dialog.UpdateLayout()
    $bitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new([int]$root.ActualWidth, [int]$root.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($root)
    $png = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    [void][IO.Directory]::CreateDirectory($Screenshots)
    $stream = [IO.File]::Create((Join-Path $Screenshots "auto-dark-mode-$Language.png"))
    try { $png.Save($stream) } finally { $stream.Dispose() }
}

try {
    $env:APPDATA = $sandbox
    $env:LOCALAPPDATA = $sandbox
    $env:ProgramData = $sandbox
    $folder = Join-Path $sandbox 'WinRust\mods'
    [void][IO.Directory]::CreateDirectory($folder)
    $lang = Join-Path $sandbox 'WinRust\lang.txt'
    $undo = Join-Path $sandbox 'WinRust\auto-dark-mode.undo.xml'
    [IO.File]::WriteAllText($lang, $Language)
    $mod = Join-Path $folder 'auto-dark-mode.txt'
    $settings = Join-Path $folder 'settings\auto-dark-mode.xml'
    [IO.File]::WriteAllText($mod, $src)
    $reg = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($key)
    $reg.SetValue('AppsUseLightTheme', 1)
    $reg.SetValue('SystemUsesLightTheme', 1)

    $zone = [TimeZoneInfo]::FindSystemTimeZoneById('W. Europe Standard Time')
    $plan = [WinRustDarkMode+Plan]::new()
    Assert-Mode (!(Get-Schedule '2026-01-01T05:59Z').Light) 'before light'
    Assert-Mode (Get-Schedule '2026-01-01T06:00Z').Light 'exact light boundary'
    Assert-Mode (!(Get-Schedule '2026-01-01T18:00Z').Light) 'exact dark boundary'
    $plan.Light = 1260; $plan.Dark = 300
    Assert-Mode (Get-Schedule '2026-05-01T23:58Z').Light 'light period spans midnight'
    $plan.Light = 150
    Assert-Mode ((Get-Schedule '2026-03-29T00:48Z').Next.ToString('HH:mm') -eq '01:00') 'nonexistent local 02:30 moves to 03:00'
    Assert-Mode ((Get-Schedule '2026-10-25T00:00Z').Next.ToString('HH:mm') -eq '00:30') 'first occurrence of 02:30'
    Assert-Mode ((Get-Schedule '2026-10-25T01:10Z').Light) 'no second switch during repeated hour'
    $plan.Solar = $true; $plan.Latitude = 52.52; $plan.Longitude = 13.405
    $summer = Get-Schedule '2026-06-21T00:00Z'
    $winter = Get-Schedule '2026-12-21T00:00Z'
    Assert-Mode ($summer.Next.Hour -eq 2 -and $winter.Next.Hour -eq 7) 'Berlin seasonal sunrise UTC'
    Assert-Mode ((Get-Schedule '2026-06-21T11:00Z').Next.Hour -eq 19) 'Berlin summer sunset UTC'
    $plan.Latitude = 89
    Assert-Mode ((Get-Schedule '2026-06-21T12:00Z').Fallback) 'polar fallback'

    $app = [WinRustDarkMode]::new()
    Invoke-Action Open
    $dialog = Get-Field window
    Assert-Mode (!(Get-Field plan).Enabled -and (Test-Values 1 1)) 'first launch does not enable automation'
    $expected = if ($Language -eq 'en') { 'Save' } else { 'Speichern' }
    Assert-Mode ($dialog.FindName('Save').Content -eq $expected) "honors WinRust language $Language"
    if ($Language -eq 'en') { Save-Example }
    $dialog.FindName('Dark').Text = '07:00'
    Invoke-Button Save
    Assert-Mode ($dialog.IsVisible -and !(Test-Path $settings)) 'equal times refused'
    $dialog.FindName('Solar').IsChecked = $true
    $dialog.FindName('Latitude').Text = '95'
    $dialog.FindName('Longitude').Text = '13,405'
    Invoke-Button Save
    Assert-Mode ($dialog.IsVisible -and !(Test-Path $settings)) 'invalid coordinates refused'
    Invoke-Button Cancel
    Assert-Mode (!(Test-Path $settings) -and (Test-Values 1 1)) 'cancel has no side effects'

    $click = [System.Windows.Forms.MouseEventArgs]::new([System.Windows.Forms.MouseButtons]::Left,1,0,0,0)
    Invoke-Action TrayClick @($null,$click)
    Invoke-Action TrayClick @($null,$click)
    Assert-Mode ((Test-Values 0 0) -and (Test-Path $undo)) 'one tray click toggles, duplicate release is ignored'
    $right = [System.Windows.Forms.MouseEventArgs]::new([System.Windows.Forms.MouseButtons]::Right,1,0,0,0)
    Invoke-Action TrayClick @($null,$right)
    $dialog = Get-Field window
    Assert-Mode ($dialog.IsVisible -and (Test-Values 0 0)) 'right click opens settings without toggling'
    if ($Language -eq 'de') {
        $dialog.FindName('Solar').IsChecked = $true
        $dialog.FindName('Latitude').Text = '52,52'
        $dialog.FindName('Longitude').Text = '13,405'
        Save-Example
    }
    $reg.SetValue('AppsUseLightTheme', 1)
    Invoke-Button Restore
    Assert-Mode ((Test-Values 1 1) -and !(Test-Path $undo) -and !(Get-Field plan).Enabled) 'Restore disables and clears the backup'
    Invoke-Button Cancel
    [IO.File]::WriteAllText($undo,'invalid')
    Invoke-Action Toggle
    Assert-Mode ((Test-Values 1 1) -and [IO.File]::ReadAllText($undo) -eq 'invalid') 'corrupt backup blocks writes'
    (Get-Field plan).Enabled = $true
    Invoke-Action Toggle
    Invoke-Action Load
    Assert-Mode ((Get-Field plan).Enabled -and !(Get-Field plan).PauseUntilUtc -and (Test-Values 1 1)) 'failed switch does not pause the schedule'
    [IO.File]::Delete($undo)

    $plan = [WinRustDarkMode+Plan]::new()
    $plan.Enabled = $true; $plan.Defer = $false
    $plan.ChangeSystem = $false
    $date = [DateTime]::Today.AddHours(22).ToUniversalTime()
    Invoke-Action Save @($plan)
    Invoke-Action Sync @($date) | Out-Null
    Assert-Mode (Test-Values 0 1) 'apps only'
    $plan.ChangeSystem = $true; $plan.ChangeApps = $false
    Invoke-Action Save @($plan)
    Invoke-Action Sync @($date) | Out-Null
    Assert-Mode (Test-Values 0 0) 'system only'
    $plan.ChangeApps = $true
    $plan.PauseUntilUtc = $date.AddHours(15).Ticks
    Invoke-Action Save @($plan)
    $app = [WinRustDarkMode]::new()
    Invoke-Action Load
    Invoke-Action Sync @($date.AddHours(14)) | Out-Null
    Assert-Mode (Test-Values 0 0) 'pause survives restart and a missed boundary'
    Invoke-Action Sync @($date.AddHours(15)) | Out-Null
    Assert-Mode (Test-Values 1 1) 'reconcile on resume'
    $reg.SetValue('AppsUseLightTheme', 0)
    Invoke-Action Sync @($date.AddHours(15)) | Out-Null
    Assert-Mode (Test-Values 0 1) 'duplicate tick respects external changes'
    Invoke-Action Toggle
    Assert-Mode ((Test-Values 1 1) -and (Get-Field plan).PauseUntilUtc -gt [datetime]::UtcNow.Ticks) 'manual override until next boundary'
    Invoke-Action Open
    $dialog = Get-Field window
    Invoke-Button Pause
    Assert-Mode ((Get-Field plan).PauseUntilUtc -eq 0) 'resume button clears manual pause'
    Invoke-Button Pause
    $seconds = ((Get-Field plan).PauseUntilUtc - [datetime]::UtcNow.Ticks) / [TimeSpan]::TicksPerSecond
    Assert-Mode ($seconds -gt 3590 -and $seconds -le 3600) 'one-hour pause'
    $next = [WinRustDarkMode+Schedule]::new((Get-Field plan), [datetime]::UtcNow, [TimeZoneInfo]::Local).Next
    $end = $next.AddMinutes(15).Ticks
    (Get-Field plan).PauseUntilUtc = $end
    Invoke-Action Toggle
    Assert-Mode ((Get-Field plan).PauseUntilUtc -eq $end) 'click does not shorten pause across a boundary'
    Invoke-Button Save
    Assert-Mode (!$dialog.IsVisible -and (Get-Field plan).PauseUntilUtc -eq $end) 'save preserves an active pause'
    $tray = [System.Windows.Forms.NotifyIcon]::new()
    $icon = [WinRustDarkMode].GetMethod('Icon',[Reflection.BindingFlags]'NonPublic,Static')
    $sun = $icon.Invoke($null,@($true))
    $moon = $icon.Invoke($null,@($false))
    foreach ($name in 'tray','sun','moon') {
        [WinRustDarkMode].GetField($name,'NonPublic,Instance').SetValue($app,(Get-Variable -ValueOnly -Name $name))
    }
    Invoke-Action Open
    $dialog = Get-Field window
    Invoke-Button Pause
    $before = $tray.Icon
    $now = [datetime]::Now
    $dialog.FindName('Light').Text = $now.AddHours($(if ($before -eq $sun) { 1 } else { -1 })).ToString('HH:mm')
    $dialog.FindName('Dark').Text = $now.AddHours($(if ($before -eq $sun) { -1 } else { 1 })).ToString('HH:mm')
    Invoke-Button Save
    Assert-Mode (!$dialog.IsVisible -and $tray.Icon -ne $before -and (($tray.Icon -eq $sun) -eq (Test-Values 1 1))) 'save refreshes the tray icon immediately'
    Invoke-Action Open
    $dialog = Get-Field window
    $dialog.FindName('Solar').IsChecked = $true
    $dialog.FindName('Latitude').Text = '52,52'
    $dialog.FindName('Longitude').Text = '13.405'
    Invoke-Button Save
    Assert-Mode (!$dialog.IsVisible -and (Get-Field plan).Latitude -eq 52.52 -and (Get-Field plan).Longitude -eq 13.405) 'save coordinates in either decimal format'
    Invoke-Action Open
    $dialog = Get-Field window
    Invoke-Button Restore
    Assert-Mode (!(Get-Field plan).Enabled -and !(Test-Path $undo)) 'restore stops a saved schedule'
    Invoke-Button Cancel
    $reg.SetValue('AppsUseLightTheme',1)
    $reg.DeleteValue('SystemUsesLightTheme',$false)
    Invoke-Action Toggle
    Invoke-Action Toggle
    Invoke-Action Toggle
    Assert-Mode (Test-Values 0 0) 'three manual changes'
    $reg.SetValue('AppsUseLightTheme',1)
    $reg.SetValue('SystemUsesLightTheme',1)
    $app = [WinRustDarkMode]::new()
    Invoke-Action Load
    Invoke-Action Open
    $dialog = Get-Field window
    Invoke-Button Restore
    Assert-Mode ((Test-Values 1 1) -and !(Test-Path $undo)) 'preserves external writes including a previously missing value'
    $reg.DeleteValue('SystemUsesLightTheme')
    Invoke-Action Toggle
    Invoke-Action Toggle
    Invoke-Action Toggle
    [IO.File]::Delete($mod)
    Invoke-Button Save
    Assert-Mode (!$dialog.IsVisible -and !(Test-Path $undo) -and ($reg.GetValue('AppsUseLightTheme') -eq 1) -and ($null -eq $reg.GetValue('SystemUsesLightTheme'))) 'removal during Save restores the original DWORD and absent value'
} finally {
    $env:APPDATA = $original
    $env:LOCALAPPDATA = $local
    $env:ProgramData = $data
    if ($dialog -and $dialog.IsVisible) { $dialog.Close() }
    if ($tray) { $tray.Dispose() }
    if ($sun) { $sun.Dispose() }
    if ($moon) { $moon.Dispose() }
    if ($reg) { $reg.Dispose(); [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($key, $false) }
    if ($settings -and [IO.File]::Exists($settings)) { [IO.File]::Delete($settings) }
    if ($mod -and [IO.File]::Exists($mod)) { [IO.File]::Delete($mod) }
    foreach ($file in @($lang,$undo)) { if ($file -and [IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
    # A graphics driver may create its own cache under the temporary profile.
    foreach ($dir in @("$folder\settings", $folder, "$sandbox\WinRust", "$sandbox\NVIDIA Corporation\umdlogs", "$sandbox\NVIDIA Corporation", $sandbox)) {
        if ($dir -and [IO.Directory]::Exists($dir) -and ![IO.Directory]::GetFileSystemEntries($dir).Length) { [IO.Directory]::Delete($dir) }
    }
}
