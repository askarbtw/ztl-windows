<#
  On windows-11-arm (DESIGN.md, Measured on ARM). Records, and fails nothing:
    - what Windows' own kbdus.dll is (plain ARM64 or ARM64X), in System32 and SysWOW64;
    - whether plain ARM64 (kbdzta) and ARM64X (kbdztx) type correctly from an ARM64,
      an x64 and an x86 process;
    - whether 32-bit processes need the SysWOW64 companion.
  Then applies the rule in DESIGN.md and prints the ARM flavour to ship.
#>
param([string] $Out = 'out')
$ErrorActionPreference = 'Stop'
$Out = [IO.Path]::GetFullPath($Out)
. (Join-Path $PSScriptRoot 'common.ps1')
$Res = Join-Path $Out 'results'
New-Item -ItemType Directory -Force $Res | Out-Null
$report = New-Object System.Collections.ArrayList
function Note([string] $s) { Write-Host $s; [void]$report.Add($s) }

# 1. Windows' own layout file.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products * -property installationPath
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvarsall.bat'
Note "## Spec 7.5 measurements ($((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version))"
$kbdusArm64x = $false
foreach ($dir in 'System32', 'SysWOW64') {
    $f = Join-Path $env:windir "$dir\kbdus.dll"
    $txt = Join-Path $Res "kbdus-$dir.txt"
    & cmd.exe /d /c "call `"$vcvars`" arm64 >nul && dumpbin /nologo /headers `"$f`" > `"$txt`"" | Out-Host
    $hit = Select-String -Path $txt -Pattern 'machine \(' -ErrorAction SilentlyContinue | Select-Object -First 1
    $line = if ($hit) { $hit.Line.Trim() } else { '(dumpbin gave no machine line)' }
    if ($dir -eq 'System32' -and $line -match 'ARM64X') { $kbdusArm64x = $true }
    Note "- Windows' $dir\kbdus.dll: $line"
}

# 2. Both ARM flavours, under test names, their own KLIDs and their own Layout Ids.
# Both stay registered until the job ends, so no later layout (the installer's
# included) can get the same Layout Id, and with it the same HKL.
$flavours = [ordered]@{ 'arm64' = 'kbdzta'; 'arm64x' = 'kbdztx' }
$works = @{}
$n = 0xF0
foreach ($fl in $flavours.Keys) {
    $name = $flavours[$fl]
    Copy-Item (Join-Path $Out "measure\$name.dll") (Join-Path $env:windir "System32\$name.dll") -Force
    Copy-Item (Join-Path $Out 'dll\wow64\kbdztl.dll') (Join-Path $env:windir "SysWOW64\$name.dll") -Force
    $klid = Get-FreeKlid $n; $n++
    $id = Get-NextLayoutId
    New-Item "$KlRoot\$klid" -Force | Out-Null
    Set-ItemProperty "$KlRoot\$klid" -Name 'Layout File' -Value "$name.dll"
    Set-ItemProperty "$KlRoot\$klid" -Name 'Layout Text' -Value "ZTL measure $fl"
    Set-ItemProperty "$KlRoot\$klid" -Name 'Layout Id' -Value $id
    Note "- $fl registered as $klid, Layout Id $id"
    $ok = $true
    foreach ($arch in 'arm64', 'x64', 'x86') {
        $m = Test-Typing $Out $arch $klid $id "measure-$fl" -Fresh:($arch -eq 'arm64')
        Note "- $fl ($name.dll) typed from an $arch process: $(if ($m) { 'WRONG - ' + $m } else { 'correct' })"
        if ($m) { $ok = $false }
    }
    $works[$fl] = $ok
    # 3. Does a 32-bit process need the SysWOW64 companion?
    $wow = Join-Path $env:windir "SysWOW64\$name.dll"
    Rename-Item $wow "$name.dll.off"
    $m = Test-Typing $Out 'x86' $klid $id "measure-$fl-nowow"
    Note "- $fl from an x86 process with no SysWOW64 companion: $(if ($m) { 'WRONG - ' + $m } else { 'correct' })"
    Rename-Item "$wow.off" "$name.dll"
}

# The rule (DESIGN.md, Measured on ARM): the flavour that types correctly from all three processes;
# if both do, the one Windows itself uses.
$pick = if ($works['arm64'] -and $works['arm64x']) { if ($kbdusArm64x) { 'arm64x' } else { 'arm64' } }
        elseif ($works['arm64x']) { 'arm64x' } elseif ($works['arm64']) { 'arm64' } else { 'none' }
$shipped = (Get-Content (Join-Path $Out 'dll\arm-flavour.txt')).Trim()
Note "- **ARM flavour by the rule: $pick** (this build ships $shipped)"
if ($pick -ne 'none' -and $pick -ne $shipped) { Note "- ACTION: rebuild with -ArmFlavour $pick" }
$report | Set-Content (Join-Path $Res 'measure-arm.md') -Encoding utf8
if ($env:GITHUB_STEP_SUMMARY) { $report | Add-Content $env:GITHUB_STEP_SUMMARY -Encoding utf8 }
# A WRONG above is a measurement, not a failure. Without this the step would exit with
# the last harness's code (GitHub's powershell wrapper exits with $LASTEXITCODE).
exit 0
