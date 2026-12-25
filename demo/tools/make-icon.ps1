<#
.SYNOPSIS
  Build demo/assets/icons/dui-demo.ico and compile dui-demo.res from the SVG brand family.
#>
param(
    [string]$IconsDir = "",
    [string]$ScratchDir = ""
)

$ErrorActionPreference = "Stop"

if (-not $IconsDir) {
    $IconsDir = Join-Path $PSScriptRoot "..\assets\icons"
}
$IconsDir = (Resolve-Path $IconsDir).Path

if (-not $ScratchDir) {
    $base = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { $env:USERPROFILE }
    $ScratchDir = Join-Path $base "AgentWorkspace\temp\scratch\$(Get-Date -Format 'yyyy-MM-dd')\dui-demo-ico"
}
New-Item -ItemType Directory -Force -Path $ScratchDir | Out-Null

$glyphSvg = Join-Path $IconsDir "dui-demo-glyph.svg"
$markSvg  = Join-Path $IconsDir "dui-demo-mark.svg"
if (-not (Test-Path $glyphSvg)) { throw "Missing $glyphSvg" }
if (-not (Test-Path $markSvg))  { throw "Missing $markSvg" }

$inkscape = "C:\Program Files\Inkscape\bin\inkscape.com"
if (-not (Test-Path $inkscape)) {
    $cmd = Get-Command inkscape.com, inkscape -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $inkscape = $cmd.Source } else { throw "Inkscape not found" }
}
$magick = (Get-Command magick.exe, magick -ErrorAction Stop | Select-Object -First 1).Source

$sizes = @(16, 24, 32, 48, 64, 128, 256)
$pngs = @()
foreach ($sz in $sizes) {
    $src = if ($sz -le 24) { $glyphSvg } else { $markSvg }
    $out = Join-Path $ScratchDir "dui-demo-$sz.png"
    & $inkscape $src --export-type=png --export-filename=$out --export-width=$sz --export-height=$sz | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $out)) {
        throw "Inkscape failed for size $sz"
    }
    $pngs += $out
}

$icoOut = Join-Path $IconsDir "dui-demo.ico"
& $magick @pngs $icoOut
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $icoOut)) {
    throw "ImageMagick failed to build $icoOut"
}
Write-Output "Generated $icoOut"

$rcExe = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\bin\*\x64\rc.exe" -ErrorAction SilentlyContinue |
    Sort-Object FullName | Select-Object -Last 1 -ExpandProperty FullName
if (-not $rcExe) {
    throw "Windows SDK rc.exe not found"
}
$rcFile = Join-Path $IconsDir "dui-demo.rc"
$resOut = Join-Path $IconsDir "dui-demo.res"
Push-Location $IconsDir
try {
    & $rcExe /nologo /fo $resOut $rcFile
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $resOut)) {
        throw "rc.exe failed with exit $LASTEXITCODE"
    }
    Write-Output "Compiled $resOut"
} finally {
    Pop-Location
}
