<#
  Spec 7.4 test 2: each layout DLL is read back through KbdLayerDescriptor and
  compared with tables.tsv, written by klc.py from the .klc.

    test-tables.ps1 -Out out -Which amd64,x86,wow64        (windows-latest)
    test-tables.ps1 -Out out -Which arm64                  (windows-11-arm)
#>
param([string] $Out = 'out', [string[]] $Which)
$ErrorActionPreference = 'Stop'
$Out = [IO.Path]::GetFullPath($Out)
$klc = Join-Path $PSScriptRoot '..\klc.py'
$map = @{
    'amd64' = @('tools\x64\kbddump.exe',       'dll\amd64\kbdztl.dll')
    'x86'   = @('tools\x86\kbddump.exe',       'dll\x86\kbdztl.dll')
    'wow64' = @('tools\x86-wow64\kbddump.exe', 'dll\wow64\kbdztl.dll')
    'arm64' = @('tools\arm64\kbddump.exe',     'dll\arm64\kbdztl.dll')
}
$dumps = Join-Path $Out 'dumps'
New-Item -ItemType Directory -Force $dumps | Out-Null
$failed = @()
foreach ($w in $Which) {
    $tool = Join-Path $Out $map[$w][0]
    $dll = Join-Path $Out $map[$w][1]
    $dump = Join-Path $dumps "tables-$w.tsv"
    & $tool $dll (Join-Path $Out 'gen\keys.tsv') $dump
    if ($LASTEXITCODE -ne 0) { $failed += "$w (dumper exit $LASTEXITCODE)"; continue }
    Write-Host "== tables, $w"
    & python $klc tables (Join-Path $Out 'gen\tables.tsv') $dump
    if ($LASTEXITCODE -ne 0) { $failed += $w }
}
if ($failed) { throw "tables differ from the .klc for: $($failed -join ', ')" }
