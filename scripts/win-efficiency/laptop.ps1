# The 10-minute test on a real Windows PC. Unzip the kit, exit Longyan Reader (its icon by the
# clock > Exit), then in PowerShell, from the kit's folder:
#     powershell -ExecutionPolicy Bypass -File laptop.ps1
# Best right after a restart, so the first load is read from the disk. It needs the reading
# model already downloaded by the app. It writes results-<PC>.zip beside itself: timings and
# facts about the PC only. The text it looks up is the kit's own (lookups.tsv), never yours.
param([string]$Model = "", [switch]$Quick)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$bin = Join-Path $here "bin"; $res = Join-Path $here "Resources"
if (-not $Model) {
    $found = @("$env:LOCALAPPDATA\LongyanReader\models") + @(Get-ChildItem "$env:LOCALAPPDATA\Packages" -Directory -Filter "*Longyan*" -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName "LocalCache\Local\LongyanReader\models" }) |
        Where-Object { Test-Path $_ } | ForEach-Object { Get-ChildItem $_ -Filter *.gguf } | Sort-Object Length -Descending | Select-Object -First 1
    if (-not $found) { throw "No reading model found. Download it in Longyan Reader first, or pass -Model path\to\file.gguf" }
    $Model = $found.FullName
}
if (Get-Process LongyanReader -ErrorAction SilentlyContinue) { Write-Warning "Longyan Reader is running: exit it first, or the memory numbers count the model twice." }
$out = Join-Path $here ("results-" + $env:COMPUTERNAME); New-Item -ItemType Directory -Force $out | Out-Null

# The PC: what the timings depend on.
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$os = Get-CimInstance Win32_OperatingSystem
$drive = (Get-Item $Model).PSDrive.Name
$disk = try { Get-Partition -DriveLetter $drive | Get-Disk | Get-PhysicalDisk | Select-Object -First 1 } catch { $null }
$battery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
$sticks = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)
@(
    "cpu: $($cpu.Name.Trim()); $($cpu.NumberOfCores) cores, $($cpu.NumberOfLogicalProcessors) threads, $($cpu.MaxClockSpeed) MHz"
    "memory: {0:N1} GB total, {1:N1} GB free at start; {2} module(s) at {3} MHz" -f ($os.TotalVisibleMemorySize / 1MB), ($os.FreePhysicalMemory / 1MB), $sticks.Count, ($sticks | Select-Object -First 1).Speed
    "disk with the model: $($disk.FriendlyName), $($disk.MediaType), $($disk.BusType)"
    "power: " + $(if ($battery) { if ($battery.BatteryStatus -eq 2) { "plugged in" } else { "on battery, $($battery.EstimatedChargeRemaining)%" } } else { "desktop (no battery)" })
    "power plan: " + ((powercfg /getactivescheme) -replace '.*\((.*)\).*', '$1')
    "windows: $($os.Caption) build $($os.BuildNumber), $env:PROCESSOR_ARCHITECTURE"
    "gpu: " + ((Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name) ($([math]::Round($_.AdapterRAM / 1GB, 1)) GB)" }) -join "; ")
    "model file: $((Get-Item $Model).Length) bytes"
    "uptime minutes: {0:N0}" -f ((Get-Date) - $os.LastBootUpTime).TotalMinutes
) | Set-Content (Join-Path $out "pc.txt") -Encoding UTF8
Get-Content (Join-Path $out "pc.txt")

function Run([string]$name, [string]$lookups, [hashtable]$settings) {
    Write-Host "== $name"
    $settings["LONGYAN_TIMING"] = "1"; $settings["LONGYAN_CHECK_MINUTES"] = "6"
    foreach ($k in $settings.Keys) { Set-Item "env:$k" $settings[$k] }
    $free = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB
    $p = Start-Process -FilePath (Join-Path $bin "BridgeCheck.exe") -ArgumentList "`"$res`"", "`"$(Join-Path $here $lookups)`"", "`"$Model`"" `
        -NoNewWindow -Wait -PassThru -RedirectStandardOutput (Join-Path $out "$name.txt") -RedirectStandardError (Join-Path $out "$name-log.txt")
    foreach ($k in $settings.Keys) { Remove-Item "env:$k" }
    Add-Content (Join-Path $out "$name-log.txt") ("settings: " + (($settings.Keys | Sort-Object | ForEach-Object { "$_=$($settings[$_])" }) -join " ") + ("; free before {0:N1} GB; exit $($p.ExitCode)" -f $free))
    Select-String -Path (Join-Path $out "$name-log.txt") -Pattern "^(card \d+:.*settled|timing: load|peak memory|memory |too slow)" | ForEach-Object { $l = $_.Line; "   " + $l.Substring(0, [math]::Min(110, $l.Length)) }
}
$all = [string]$cpu.NumberOfLogicalProcessors
Run "base" "lookups.tsv" @{}                                   # the first load: from the disk after a restart
Run "base-again" "lookups.tsv" @{}                             # the same, the file now in Windows' cache
Run "eye" "eye.tsv" @{}                                        # eyes nobody clicked; the first card through the eye
Run "cancel" "cancel.tsv" @{}                                  # a second selection while the first card is reading
if (-not $Quick) {
    Run "as-before" "lookups.tsv" @{ LONGYAN_KEPT_PROMPTS = "2"; LONGYAN_LOW_PRIORITY = "0" }   # what a switch can put back as before 1.2
    Run "threads-all" "lookups.tsv" @{ LONGYAN_THREADS = $all }  # also the slow cores, on a chip that has both kinds
    Run "threads-half" "lookups.tsv" @{ LONGYAN_THREADS = [string][math]::Max(1, [int]($cpu.NumberOfCores)) }
    Run "reload" "reload.tsv" @{ LONGYAN_IDLE_UNLOAD = "15" }    # unload when idle, load again; then memory given back
}
$zip = Join-Path $here ("results-" + $env:COMPUTERNAME + ".zip")
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path (Join-Path $out "*") -DestinationPath $zip
Write-Host "`nDone. Send this file: $zip"
