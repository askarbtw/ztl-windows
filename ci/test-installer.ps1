<#
  Spec 7.4 tests 3-6, on the installer the build made:
    A. Kazakh absent: install, type every key from every process architecture,
       install again (one registration), uninstall (nothing left, languages as before).
    B. Kazakh present with Windows' own keyboard: install, uninstall; that keyboard survives.
    C. Beside an older layout: a stand-in KLID naming tlatin.dll is reported and left untouched.

    test-installer.ps1 -Out out -Harness x64,x86            (windows-latest)
    test-installer.ps1 -Out out -Harness arm64,x64,x86      (windows-11-arm)
#>
param([string] $Out = 'out', [string[]] $Harness)
$ErrorActionPreference = 'Stop'
$Out = [IO.Path]::GetFullPath($Out)
. (Join-Path $PSScriptRoot 'common.ps1')

$Exe = (Get-ChildItem (Join-Path $Out 'installer\ZTL-Windows-*.exe')).FullName
$AppKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{9534D843-F525-4DB4-BC8E-A694218DCEAD}_is1'
$ZtlKey = 'HKLM:\SOFTWARE\ZTL\Keyboard'
$Logs = Join-Path $Out 'results'
New-Item -ItemType Directory -Force $Logs | Out-Null
$Native = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
$Failures = New-Object System.Collections.ArrayList
function Fail([string] $m) { Write-Host "FAIL: $m"; [void]$Failures.Add($m) }

# Waits for the process itself only (Start-Process -Wait would also wait for anything
# it started, such as a long-lived input process).
function Wait-Exit($p, [string] $What) {
    if (-not $p.WaitForExit(300000)) { Fail "$What : still running after 5 minutes"; return -1 }
    return $p.ExitCode
}

function Install-Ztl([string] $Tag) {
    $log = Join-Path $Logs "setup-$Tag.log"
    $p = Start-Process $Exe -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$log`"" -PassThru
    $code = Wait-Exit $p "$Tag setup"
    if ($code -ne 0) { Fail "$Tag : setup exit code $code" }
    Get-Content $log | Select-String 'ZTL:' | ForEach-Object { Write-Host "  $($_.Line)" }
    return $log
}

function Uninstall-Ztl([string] $Tag) {
    $u = (Get-ItemProperty $AppKey -ErrorAction SilentlyContinue).UninstallString
    if (-not $u) { Fail "$Tag : no uninstall entry"; return }
    $log = Join-Path $Logs "uninstall-$Tag.log"
    $p = Start-Process $u.Trim('"') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$log`"" -PassThru
    Wait-Exit $p "$Tag uninstall" | Out-Null
    # The uninstaller re-launches itself from TEMP; wait for it to finish.
    for ($i = 0; $i -lt 120 -and (Test-Path $AppKey); $i++) { Start-Sleep -Milliseconds 500 }
    if (Test-Path $AppKey) { Fail "$Tag : uninstall entry still present after 60 s" }
    if (Test-Path $log) { Get-Content $log | Select-String 'ZTL:' | ForEach-Object { Write-Host "  $($_.Line)" } }
}

# The file is gone, or Windows will delete it at the next restart (when it was in use).
function Test-FileGone([string] $Path, [string] $Tag) {
    if (-not (Test-Path $Path)) { return }
    # PendingFileRenameOperations holds pairs (source, target); an empty target is a delete.
    $pending = @((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations)
    $queued = $false
    for ($i = 0; $i + 1 -lt $pending.Count; $i += 2) {
        if ($pending[$i] -ieq "\??\$Path" -and -not $pending[$i + 1]) { $queued = $true }
    }
    if ($queued) { Write-Host "  $Path is in use; Windows deletes it at the next restart" }
    else { Fail "$Tag : $Path left behind" }
}

# The per-user step ran and the keyboard is in this person's list.
function Test-PerUser([string] $Tag, [string] $Log, [string] $Klid) {
    if (-not (Select-String -Path $Log -Pattern 'per-user step for the original user: 0, ok=1' -Quiet)) {
        Fail "$Tag : the per-user step did not succeed"
    }
    $tip = ('043F:{0}' -f $Klid).ToUpper()
    # foreach, not the pipeline: the cmdlet writes the whole list as one object.
    $mine = foreach ($l in (Get-WinUserLanguageList)) { if ($l.InputMethodTips | Where-Object { $_.ToUpper() -eq $tip }) { $l } }
    if (-not $mine) { Fail "$Tag : $tip is not among this person's keyboards" }
    else { Write-Host "  $tip is listed under $($mine.LanguageTag)" }
}

function Test-Installed([string] $Tag) {
    $ours = @(Get-KlidsByFile 'kbdztl.dll')
    if ($ours.Count -ne 1) { Fail "$Tag : $($ours.Count) registrations of kbdztl.dll, want 1" }
    $z = Get-ItemProperty $ZtlKey -ErrorAction SilentlyContinue
    if (-not $z -or $z.KLID -ne $ours[0]) { Fail "$Tag : HKLM\SOFTWARE\ZTL\Keyboard does not name $($ours[0])" }
    $sys = Join-Path $env:windir 'System32\kbdztl.dll'
    $want = (Get-FileHash (Join-Path $Out "dll\$Native\kbdztl.dll")).Hash
    if (-not (Test-Path $sys) -or (Get-FileHash $sys).Hash -ne $want) { Fail "$Tag : System32\kbdztl.dll is not the $Native build" }
    $wow = Join-Path $env:windir 'SysWOW64\kbdztl.dll'
    if (-not (Test-Path $wow) -or (Get-FileHash $wow).Hash -ne (Get-FileHash (Join-Path $Out 'dll\wow64\kbdztl.dll')).Hash) {
        Fail "$Tag : SysWOW64\kbdztl.dll is not the wow64 build"
    }
    $props = Get-ItemProperty "$KlRoot\$($ours[0])"
    Write-Host "  registered $($ours[0]): Layout Id $($props.'Layout Id'), Text '$($props.'Layout Text')', Display '$($props.'Layout Display Name')'"
    return @{ Klid = $ours[0]; LayoutId = $props.'Layout Id' }
}

function Test-Removed([string] $Tag, [string] $LangBefore) {
    $left = @(Get-KlidsByFile 'kbdztl.dll')
    if ($left.Count) { Fail "$Tag : registrations left: $($left -join ', ')" }
    if (Test-Path $ZtlKey) { Fail "$Tag : HKLM\SOFTWARE\ZTL\Keyboard left" }
    if (Test-Path 'HKCU:\Software\ZTL') { Fail "$Tag : HKCU\Software\ZTL left" }
    Test-FileGone (Join-Path $env:windir 'System32\kbdztl.dll') $Tag
    Test-FileGone (Join-Path $env:windir 'SysWOW64\kbdztl.dll') $Tag
    $after = Get-LangList
    Write-Host "  languages after uninstall: $after"
    if ($after -ne $LangBefore) { Fail "$Tag : language list changed. before: [$LangBefore] after: [$after]" }
}

$OriginalLanguages = Get-WinUserLanguageList
Write-Host "Machine: $env:PROCESSOR_ARCHITECTURE, $((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version)"

# --- A. Kazakh absent ----------------------------------------------------------------
Write-Host "`n### A. Kazakh absent"
$before = Get-LangList
Write-Host "  languages before: $before"
if ($before -match '(^|; )kk') { Write-Host '  note: Kazakh is already present on this machine' }
$log = Install-Ztl 'A1'
$reg = Test-Installed 'A1'
Write-Host "  languages after install: $(Get-LangList)"
Test-PerUser 'A1' $log $reg.Klid
foreach ($arch in $Harness) {
    $m = Test-Typing $Out $arch $reg.Klid $reg.LayoutId 'installed'
    if ($m) { Fail $m }
}
Install-Ztl 'A2' | Out-Null
$reg2 = Test-Installed 'A2'
if ($reg2.Klid -ne $reg.Klid -or $reg2.LayoutId -ne $reg.LayoutId) { Fail "A2 : reinstall moved $($reg.Klid)/$($reg.LayoutId) to $($reg2.Klid)/$($reg2.LayoutId)" }
Uninstall-Ztl 'A'
Test-Removed 'A' $before

# --- B. Kazakh present with Windows' own keyboard ----------------------------------
Write-Host "`n### B. Kazakh present with Windows' keyboard"
Set-WinUserLanguageList $OriginalLanguages -Force   # start clean, whatever A left
$list = Get-WinUserLanguageList
if (-not $(foreach ($l in $list) { if ($l.LanguageTag -like 'kk*') { $l } })) { $list.Add('kk-KZ') }
Set-WinUserLanguageList $list -Force
$before = Get-LangList
Write-Host "  languages before: $before"
if ($before -notmatch '043F:0000043F') { Write-Host "  note: Windows' Kazakh keyboard is not listed after adding kk-KZ" }
$log = Install-Ztl 'B'
$reg = Test-Installed 'B'
Write-Host "  languages after install: $(Get-LangList)"
Test-PerUser 'B' $log $reg.Klid
Uninstall-Ztl 'B'
Test-Removed 'B' $before
Set-WinUserLanguageList $OriginalLanguages -Force

# --- C. Beside an older layout ----------------------------------------------------
Write-Host "`n### C. Beside an older layout (stand-in)"
$old = 'a0fe043f'
$oldId = Get-NextLayoutId
New-Item "$KlRoot\$old" -Force | Out-Null
Set-ItemProperty "$KlRoot\$old" -Name 'Layout File' -Value 'tlatin.dll'
Set-ItemProperty "$KlRoot\$old" -Name 'Layout Text' -Value 'Tork Latin (2025 stand-in)'
Set-ItemProperty "$KlRoot\$old" -Name 'Layout Id' -Value $oldId
$snapshot = (Get-ItemProperty "$KlRoot\$old" | Out-String)
$log = Install-Ztl 'C'
if (-not (Select-String -Path $log -Pattern "older layout tlatin.dll found: $old" -Quiet)) { Fail 'C : the older layout was not reported' }
Test-Installed 'C' | Out-Null
Uninstall-Ztl 'C'
if (-not (Test-Path "$KlRoot\$old") -or (Get-ItemProperty "$KlRoot\$old" | Out-String) -ne $snapshot) { Fail 'C : the older layout was changed' }
Remove-Item "$KlRoot\$old" -Recurse
Set-WinUserLanguageList $OriginalLanguages -Force

if ($Failures.Count) {
    Write-Host "`n$($Failures.Count) failure(s):"
    $Failures | ForEach-Object { Write-Host "  $_" }
    exit 1
}
Write-Host "`nAll installer tests passed on $env:PROCESSOR_ARCHITECTURE."
