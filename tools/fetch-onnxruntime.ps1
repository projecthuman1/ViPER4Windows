# Downloads ONNX Runtime (MIT, Microsoft; the CPU build) for Cleanify Studio's
# stem model runner (v4w-stems.exe) into third_party\onnxruntime
# (onnxruntime.dll). The zip is checked against its SHA-256 before use. A
# build tool only: the app itself never runs PowerShell.
param(
  [string]$Version = '1.32.0',
  [string]$Sha256 = 'aaa1d04fcf86bd31e84b90bc0cbde80e632bd0720dcc5d8ba05c4fe45c09d127'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dest = Join-Path $root 'third_party\onnxruntime'
if (Test-Path (Join-Path $dest 'onnxruntime.dll')) { "onnxruntime already present"; return }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("v4w-ort-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force $tmp | Out-Null
$name = "onnxruntime-win-x64-$Version"
$zip = Join-Path $tmp "$name.zip"
$ProgressPreference = 'SilentlyContinue'
Invoke-WebRequest "https://github.com/microsoft/onnxruntime/releases/download/v$Version/$name.zip" -OutFile $zip -UseBasicParsing
$got = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
if ($got -ne $Sha256) { Remove-Item $tmp -Recurse -Force; throw "onnxruntime zip SHA-256 mismatch: $got" }
Expand-Archive $zip $tmp -Force
New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item (Join-Path $tmp "$name\lib\onnxruntime.dll") $dest
Copy-Item (Join-Path $tmp "$name\LICENSE") (Join-Path $dest 'LICENSE.txt')
Remove-Item $tmp -Recurse -Force
"onnxruntime ready in $dest"
