# Takes memory and holds it, so the benchmark runs as on a PC with less.
#   hog.ps1 -GB 9 -Seconds 900 [-Flag file]     holds 9 GB for 15 minutes (or until killed)
#   hog.ps1 -GB 13 -Seconds 0                   takes 13 GB and lets go at once: this empties
#                                               Windows' file cache, so the next model load
#                                               reads the file from the disk
param([int]$GB = 8, [int]$Seconds = 600, [string]$Flag = "")
$chunks = @()
for ($i = 0; $i -lt $GB; $i++) {
    $p = [System.Runtime.InteropServices.Marshal]::AllocHGlobal([IntPtr](1GB))
    # Every page written, so it is really held.
    for ($o = 0; $o -lt 1GB; $o += 4096) { [System.Runtime.InteropServices.Marshal]::WriteByte($p, $o, 1) }
    $chunks += $p
}
$os = Get-CimInstance Win32_OperatingSystem
"holding $GB GB; free now {0:N1} GB of {1:N1} GB" -f ($os.FreePhysicalMemory / 1MB), ($os.TotalVisibleMemorySize / 1MB)
if ($Flag) { Set-Content -Path $Flag -Value "holding" }
if ($Seconds -gt 0) { Start-Sleep -Seconds $Seconds }
foreach ($p in $chunks) { [System.Runtime.InteropServices.Marshal]::FreeHGlobal($p) }
