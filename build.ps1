<#
  Builds ZTL-Windows-<version>.exe from "Tork Latin.klc" on a GitHub Windows x64 machine.
  Nothing is downloaded: it uses the preinstalled Visual Studio (found with vswhere),
  Windows SDK, Python and Inno Setup.

    powershell -File build.ps1 [-ArmFlavour arm64x|arm64] [-Out out] [-NoPackage]

  -NoPackage stops before the installer, so the files it ships can be signed first;
  package.ps1 then builds the installer from them.

  Output (under -Out):
    gen/                      generated C/RC/DEF and the expectations (keys, expected, tables)
    dll/<arch>/kbdztl.dll     amd64, arm64 (the chosen flavour), x86, wow64
    measure/                  kbdzta.dll (plain ARM64) and kbdztx.dll (ARM64X), for the ARM measurement
    tools/<arch>/             kbdtest.exe, kbddump.exe (x64, x86, x86-wow64, arm64), ztlsetup.exe (x86)
    inspect/                  dumpbin output per DLL
    installer/                ZTL-Windows-<version>.exe and its .sha256 (package.ps1)
#>
param(
    [ValidateSet('arm64x', 'arm64')] [string] $ArmFlavour = 'arm64x',
    [string] $Out = 'out',
    [switch] $NoPackage
)
$ErrorActionPreference = 'Stop'
$Here = $PSScriptRoot
$Out = [IO.Path]::GetFullPath((Join-Path (Get-Location) $Out))
$Gen = Join-Path $Out 'gen'
New-Item -ItemType Directory -Force $Out, $Gen | Out-Null

# --- toolchain -------------------------------------------------------------------
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'vswhere found no Visual Studio with the C++ tools' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvarsall.bat'
Write-Host "Visual Studio: $vs"
& $vswhere -latest -products * -format json | Out-File -Encoding utf8 (Join-Path $Out 'vswhere.json')

# Runs cmd lines inside vcvarsall <arch>; throws on the first failure.
function Invoke-Vc([string] $VcArch, [string[]] $Lines) {
    $bat = Join-Path $Out "step-$VcArch-$([guid]::NewGuid().ToString('N').Substring(0,8)).cmd"
    $body = @('@echo off', "call `"$vcvars`" $VcArch >nul || exit /b 1")
    foreach ($l in $Lines) { $body += $l; $body += 'if errorlevel 1 exit /b 1' }
    Set-Content -Path $bat -Value $body -Encoding ascii
    & cmd.exe /d /c $bat | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "build step failed ($VcArch): $($Lines -join ' | ')" }
    Remove-Item $bat
}

# --- 1. generate ----------------------------------------------------------------
& python (Join-Path $Here 'klc.py') generate (Join-Path $Here 'Tork Latin.klc') $Gen
if ($LASTEXITCODE -ne 0) { throw 'klc.py generate failed' }
$env_ = @{}
Get-Content (Join-Path $Gen 'layout.env') -Encoding utf8 | ForEach-Object { $k, $v = $_ -split '=', 2; $env_[$k] = $v }
$Name = $env_.NAME; $Version = $env_.VERSION
Write-Host "Layout $Name, version $Version, company '$($env_.COMPANY)'"

# --- 2. compile the layout DLLs ----------------------------------------------------
$cl = '/nologo /c /W4 /WX /O1 /GS- /Zl /Brepro /utf-8 /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 /DWINVER=0x0A00'
$link = '/nologo /DLL /NOENTRY /NODEFAULTLIB /INCREMENTAL:NO /RELEASE /Brepro /SUBSYSTEM:NATIVE /DYNAMICBASE /NXCOMPAT ' +
        '/MERGE:.rdata=.data /MERGE:.edata=.data /MERGE:.bss=.data /SECTION:.data,R /IGNORE:4254 /OPT:REF /OPT:ICF'
$src = Join-Path $Gen "$Name.c"
$rcFile = Join-Path $Gen "$Name.rc"
$res = Join-Path $Gen "$Name.res"
Invoke-Vc 'x64' @("rc /nologo /fo `"$res`" `"$rcFile`"")

# Builds one DLL. $Dll is the file name without .dll (the LIBRARY name follows it).
function Build-Dll([string] $Flavour, [string] $Dll, [string] $Dir) {
    $obj = Join-Path $Gen "obj-$Flavour"
    New-Item -ItemType Directory -Force $obj, $Dir | Out-Null
    $def = Join-Path $obj "$Dll.def"
    Set-Content -Path $def -Encoding ascii -Value "LIBRARY $($Dll.ToUpper())`r`nEXPORTS`r`n    KbdLayerDescriptor @1"
    $outDll = Join-Path $Dir "$Dll.dll"
    switch ($Flavour) {
        'amd64' { Invoke-Vc 'x64' @("cl $cl /Fo`"$obj\l.obj`" `"$src`"",
                                    "link $link /MACHINE:X64 /DEF:`"$def`" /OUT:`"$outDll`" `"$obj\l.obj`" `"$res`"") }
        'x86'   { Invoke-Vc 'x64_x86' @("cl $cl /Fo`"$obj\l.obj`" `"$src`"",
                                        "link $link /MACHINE:X86 /DEF:`"$def`" /OUT:`"$outDll`" `"$obj\l.obj`" `"$res`"") }
        'wow64' { Invoke-Vc 'x64_x86' @("cl $cl /DBUILD_WOW6432 /D_WOW6432_ /Fo`"$obj\l.obj`" `"$src`"",
                                        "link $link /MACHINE:X86 /DEF:`"$def`" /OUT:`"$outDll`" `"$obj\l.obj`" `"$res`"") }
        'arm64' { Invoke-Vc 'x64_arm64' @("cl $cl /Fo`"$obj\l.obj`" `"$src`"",
                                          "link $link /MACHINE:ARM64 /DEF:`"$def`" /OUT:`"$outDll`" `"$obj\l.obj`" `"$res`"") }
        'arm64x' {
            # ARM64X: the same tables compiled as ARM64 and as ARM64EC in one file.
            # libcmt.lib only supplies the load configuration and the hybrid metadata.
            Invoke-Vc 'x64_arm64' @("cl $cl /Fo`"$obj\native.obj`" `"$src`"",
                                    "cl $cl /arm64EC /Fo`"$obj\ec.obj`" `"$src`"",
                                    "link $link /MACHINE:ARM64X /DEF:`"$def`" /DEFARM64NATIVE:`"$def`" /OUT:`"$outDll`" `"$obj\native.obj`" `"$obj\ec.obj`" `"$res`" libcmt.lib") }
    }
    return $outDll
}

$dlls = [ordered]@{}
$dlls['amd64'] = Build-Dll 'amd64' $Name (Join-Path $Out 'dll\amd64')
$dlls['x86']   = Build-Dll 'x86'   $Name (Join-Path $Out 'dll\x86')
$dlls['wow64'] = Build-Dll 'wow64' $Name (Join-Path $Out 'dll\wow64')
$dlls['arm64'] = Build-Dll $ArmFlavour $Name (Join-Path $Out 'dll\arm64')
# Both ARM flavours under test names, for the ARM measurement (DESIGN.md).
$dlls['measure-arm64']  = Build-Dll 'arm64'  'kbdzta' (Join-Path $Out 'measure')
$dlls['measure-arm64x'] = Build-Dll 'arm64x' 'kbdztx' (Join-Path $Out 'measure')
Set-Content -Path (Join-Path $Out 'dll\arm-flavour.txt') -Value $ArmFlavour -Encoding ascii

# --- 3. the test and helper programs ----------------------------------------------
$tcl = '/nologo /W3 /O1 /MT /utf-8 /DUNICODE /D_UNICODE'
# Every tool carries an embedded manifest that asks for no elevation. Without one, UAC's
# installer detection treats ztlsetup.exe (a name with "setup" in it) as an installer and
# refuses to start it unelevated (error 740), so the per-user step failed on a real PC.
# The linker's default UAC fragment is level='asInvoker'; EMBED puts it inside the exe
# (the default writes a separate .manifest file, which the installer does not ship).
$tlink = '/link /MANIFEST:EMBED'
$tools = Join-Path $Here 'tools'
# The shipped helper gets version information (gen/ztlsetup.rc) naming the same product
# and version as the layout DLL, as code signing requires.
Invoke-Vc 'x64' @("rc /nologo /fo `"$Gen\ztlsetup.res`" `"$Gen\ztlsetup.rc`"")
function Build-Tool([string] $VcArch, [string] $Dir, [string] $Extra, [string[]] $Names) {
    New-Item -ItemType Directory -Force $Dir | Out-Null
    $lines = foreach ($n in $Names) {
        $r = Join-Path $Gen "$n.res"
        $resArg = if (Test-Path $r) { "`"$r`"" } else { '' }
        "cl $tcl $Extra /Fo`"$Dir\\`" /Fe`"$Dir\$n.exe`" `"$tools\$n.c`" user32.lib $resArg $tlink"
    }
    Invoke-Vc $VcArch $lines
}
Build-Tool 'x64'       (Join-Path $Out 'tools\x64')       '' @('kbdtest', 'kbddump')
Build-Tool 'x64_x86'   (Join-Path $Out 'tools\x86')       '' @('kbdtest', 'kbddump', 'ztlsetup')
Build-Tool 'x64_x86'   (Join-Path $Out 'tools\x86-wow64') '/DBUILD_WOW6432 /D_WOW6432_' @('kbddump')
Build-Tool 'x64_arm64' (Join-Path $Out 'tools\arm64')     '' @('kbdtest', 'kbddump')
Get-ChildItem (Join-Path $Out 'tools') -Recurse -Filter *.obj | Remove-Item
# The shipped helper must say asInvoker in its embedded manifest (see $tlink).
$helper = Join-Path $Out 'tools\x86\ztlsetup.exe'
if ([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($helper)) -notmatch "level=.asInvoker.") {
    throw 'ztlsetup.exe has no embedded asInvoker manifest; UAC would refuse to start it unelevated'
}
Write-Host 'ztlsetup.exe: embedded manifest asks for no elevation.'
$hv = [Diagnostics.FileVersionInfo]::GetVersionInfo($helper)
if ($hv.ProductName -ne $env_.TEXT -or $hv.ProductVersion -ne $Version) {
    throw "ztlsetup.exe names product '$($hv.ProductName)' $($hv.ProductVersion), not '$($env_.TEXT)' $Version"
}

# --- 4. inspect every DLL ----------------------------------------------------
$inspect = Join-Path $Out 'inspect'
New-Item -ItemType Directory -Force $inspect | Out-Null
# The machine line dumpbin prints, e.g. "8664 machine (x64)" or "AA64 machine (ARM64) (ARM64X)".
$machines = @{ 'amd64' = '8664 machine \(x64\)\s*$'; 'x86' = '14C machine \(x86\)\s*$'; 'wow64' = '14C machine \(x86\)\s*$';
               'measure-arm64' = 'AA64 machine \(ARM64\)\s*$'; 'measure-arm64x' = 'AA64 machine \(ARM64\).*ARM64X' }
$machines['arm64'] = if ($ArmFlavour -eq 'arm64x') { $machines['measure-arm64x'] } else { $machines['measure-arm64'] }
$problems = @()
foreach ($k in $dlls.Keys) {
    $dll = $dlls[$k]
    $txt = Join-Path $inspect "$k.txt"
    Invoke-Vc 'x64' @("dumpbin /nologo /headers /exports `"$dll`" > `"$txt`"")
    $d = Get-Content $txt -Raw
    $machineLine = ([regex]::Match($d, '(?m)^\s*[0-9A-F]+ machine \(.*$')).Value.Trim()
    $exportPart = ($d -split 'ordinal\s+hint\s+RVA\s+name', 2)[1]
    $exports = if ($exportPart) { [regex]::Matches(($exportPart -split '(?m)^\s*Summary', 2)[0], '(?m)^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]{8}\s+(\S+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique }  # ARM64X may list it per view
    if ($machineLine -notmatch $machines[$k]) { $problems += "$k : machine line is '$machineLine'" }
    if (($exports -join ',') -ne 'KbdLayerDescriptor') { $problems += "$k : exports are '$($exports -join ',')'" }
    if ($d -match '(?m)^\s+Shared\s*$') { $problems += "$k : has a shared section" }
    $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($dll)
    if ($vi.FileVersion -ne $Version) { $problems += "$k : FileVersion '$($vi.FileVersion)'" }
    if ($vi.ProductName -ne $env_.TEXT -or $vi.ProductVersion -ne $Version) { $problems += "$k : product '$($vi.ProductName)' $($vi.ProductVersion)" }
    if ($vi.CompanyName -ne $env_.COMPANY -or $vi.LegalCopyright -match '@') { $problems += "$k : credit lines '$($vi.CompanyName)' / '$($vi.LegalCopyright)'" }
    & (Join-Path $Out 'tools\x64\kbddump.exe') --string $dll (Join-Path $inspect "$k.string1000.txt")
    if ($LASTEXITCODE -ne 0) { $problems += "$k : no resource string 1000" }
    elseif ((Get-Content (Join-Path $inspect "$k.string1000.txt") -Encoding utf8 -Raw).Trim() -ne $env_.TEXT) {
        $problems += "$k : string 1000 is not '$($env_.TEXT)'"
    }
    Write-Host ("{0,-15} {1,7} bytes  {2}" -f $k, (Get-Item $dll).Length, (Get-FileHash $dll -Algorithm SHA256).Hash)
}
if ($problems) { $problems | ForEach-Object { Write-Host "INSPECT FAIL $_" }; throw 'DLL inspection failed' }
Write-Host 'Inspection: every DLL has the right machine, one export, no shared section, version and name.'

# --- 5. package ------------------------------------------------------------------
if ($NoPackage) { return }
& (Join-Path $Here 'package.ps1') -Out $Out
