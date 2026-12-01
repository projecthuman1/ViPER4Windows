# Downloads the LGPL static ffmpeg build used by the "Remaster file" feature
# into third_party\ffmpeg (bin\ffmpeg.exe, bin\ffprobe.exe, LICENSE.txt).
param([string]$Asset = 'ffmpeg-n8.1-latest-win64-lgpl-8.1.zip')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dest = Join-Path $root 'third_party\ffmpeg'
if (Test-Path (Join-Path $dest 'bin\ffmpeg.exe')) { "ffmpeg already present"; return }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("v4w-ffmpeg-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force $tmp | Out-Null
$zip = Join-Path $tmp $Asset
$ProgressPreference = 'SilentlyContinue'
Invoke-WebRequest "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/$Asset" -OutFile $zip -UseBasicParsing
Expand-Archive $zip $tmp -Force
$src = Get-ChildItem $tmp -Directory | Select-Object -First 1
New-Item -ItemType Directory -Force (Join-Path $dest 'bin') | Out-Null
Copy-Item (Join-Path $src.FullName 'bin\ffmpeg.exe'), (Join-Path $src.FullName 'bin\ffprobe.exe') (Join-Path $dest 'bin')
Copy-Item (Join-Path $src.FullName 'LICENSE.txt') $dest -ErrorAction SilentlyContinue
Remove-Item $tmp -Recurse -Force
"ffmpeg ready in $dest"
