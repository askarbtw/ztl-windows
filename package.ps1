<#
  Builds ZTL-Windows-<version>.exe with Inno Setup from what build.ps1 left in -Out:
  the layout DLLs (dll/<arch>/kbdztl.dll) and the helper (tools/x86/ztlsetup.exe).
  Between the two scripts those files may be replaced by their signed copies.

    powershell -File package.ps1 [-Out out] [-RequireSigned]

  -RequireSigned fails unless every shipped file carries a valid Authenticode signature.
#>
param(
    [string] $Out = 'out',
    [switch] $RequireSigned
)
$ErrorActionPreference = 'Stop'
$Here = $PSScriptRoot
$Out = [IO.Path]::GetFullPath((Join-Path (Get-Location) $Out))

$env_ = @{}
Get-Content (Join-Path $Out 'gen\layout.env') -Encoding utf8 | ForEach-Object { $k, $v = $_ -split '=', 2; $env_[$k] = $v }
$Version = $env_.VERSION

# The files the installer ships: same product, same version, and signed when asked.
$shipped = @('dll\amd64\kbdztl.dll', 'dll\x86\kbdztl.dll', 'dll\wow64\kbdztl.dll', 'dll\arm64\kbdztl.dll', 'tools\x86\ztlsetup.exe')
$problems = @()
foreach ($rel in $shipped) {
    $f = Join-Path $Out $rel
    if (-not (Test-Path $f)) { $problems += "$rel is missing"; continue }
    $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($f)
    if ($vi.ProductName -ne $env_.TEXT -or $vi.ProductVersion -ne $Version) { $problems += "$rel : product '$($vi.ProductName)' $($vi.ProductVersion)" }
    $sig = Get-AuthenticodeSignature $f
    Write-Host ("{0,-22} signature {1}{2}" -f $rel, $sig.Status, $(if ($sig.SignerCertificate) { " ($($sig.SignerCertificate.Subject))" } else { '' }))
    if ($RequireSigned -and $sig.Status -ne 'Valid') { $problems += "$rel is not validly signed: $($sig.Status)" }
}
if ($problems) { $problems | ForEach-Object { Write-Host "PACKAGE FAIL $_" }; throw 'the files to ship are not ready' }

$iscc = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'
if (-not (Test-Path $iscc)) { throw "Inno Setup not found at $iscc" }
Write-Host "Inno Setup: $((Get-Item $iscc).VersionInfo.ProductVersion)"
$instDir = Join-Path $Out 'installer'
New-Item -ItemType Directory -Force $instDir | Out-Null
& $iscc /Q "/DDist=$Out" "/DAppVersion=$Version" "/DProduct=$($env_.TEXT)" "/DCompany=$($env_.COMPANY)" "/DCopyright=$($env_.COPYRIGHT)" "/O$instDir" (Join-Path $Here 'installer\ztl.iss')
if ($LASTEXITCODE -ne 0) { throw 'ISCC failed' }
$exe = Join-Path $instDir "ZTL-Windows-$Version.exe"
$vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
# Inno Setup pads its version strings with trailing spaces (it patches a fixed-size resource).
if ($vi.ProductName.Trim() -ne $env_.TEXT -or $vi.ProductVersion.Trim() -ne $Version) { throw "installer names product '$($vi.ProductName)' $($vi.ProductVersion)" }
Write-Host "Installer product: '$($vi.ProductName.Trim())' $($vi.ProductVersion.Trim()) (padded to $($vi.ProductName.Length) characters by Inno Setup)"
$hash = (Get-FileHash $exe -Algorithm SHA256).Hash.ToLower()
[IO.File]::WriteAllText("$exe.sha256", "$hash  ZTL-Windows-$Version.exe`n")
Write-Host "Installer: $exe ($((Get-Item $exe).Length) bytes) sha256 $hash"
