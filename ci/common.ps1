# Helpers shared by test-installer.ps1 and measure-arm.ps1. Dot-source it.

$KlRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts'
$Klc = Join-Path $PSScriptRoot '..\klc.py'

# KLIDs whose Layout File is $File.
function Get-KlidsByFile([string] $File) {
    Get-ChildItem $KlRoot | Where-Object {
        $f = (Get-ItemProperty $_.PSPath -Name 'Layout File' -ErrorAction SilentlyContinue).'Layout File'
        $f -and ($f.Trim() -ieq $File)
    } | ForEach-Object { $_.PSChildName }
}

function Get-NextLayoutId {
    $max = 0
    foreach ($k in Get-ChildItem $KlRoot) {
        $id = (Get-ItemProperty $k.PSPath -Name 'Layout Id' -ErrorAction SilentlyContinue).'Layout Id'
        if ($id) { $v = [Convert]::ToInt32($id.Trim(), 16); if ($v -gt $max) { $max = $v } }
    }
    '{0:x4}' -f ($max + 1)
}

function Get-FreeKlid([int] $From = 1) {
    for ($n = $From; $n -le 255; $n++) {
        $k = 'a0{0:x2}043f' -f $n
        if (-not (Test-Path "$KlRoot\$k")) { return $k }
    }
    throw 'no free KLID'
}

# This person's languages and keyboards, as one comparable string.
function Get-LangList {
    # Get-WinUserLanguageList writes the whole list as one object, so the pipeline
    # would see it once; foreach walks the languages one by one.
    $all = foreach ($l in (Get-WinUserLanguageList)) {
        $l.LanguageTag + '=' + (($l.InputMethodTips | Sort-Object) -join ',')
    }
    $all -join '; '
}

# Types every key through the harness of one process architecture and compares.
# Returns $null on success, or a failure message. Native output goes to the host,
# never into the return value. -Fresh: the layout must not have been loaded before
# (a measurement must not reuse another file's loaded tables).
function Test-Typing([string] $Out, [string] $Arch, [string] $Klid, [string] $LayoutId, [string] $Tag, [switch] $Fresh) {
    $harness = Join-Path $Out "tools\$Arch\kbdtest.exe"
    $result = Join-Path $Out "results\typing-$Tag-$Arch.tsv"
    New-Item -ItemType Directory -Force (Split-Path $result) | Out-Null
    & $harness $Klid $LayoutId (Join-Path $Out 'gen\keys.tsv') $result | Out-Host
    $code = $LASTEXITCODE
    $head = if (Test-Path $result) { Get-Content $result -TotalCount 1 } else { '' }
    Write-Host $head
    if ($code -ne 0) { return "typing $Tag/$Arch : harness exit $code" }
    if ($Fresh -and $head -match 'already_loaded=1') { return "typing $Tag/$Arch : layout was already loaded, measurement invalid" }
    Write-Host "== typing, $Tag, $Arch process"
    & python $Klc typing (Join-Path $Out 'gen\expected.tsv') $result | Out-Host
    if ($LASTEXITCODE -ne 0) { return "typing $Tag/$Arch : wrong characters" }
    return $null
}
