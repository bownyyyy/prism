[CmdletBinding()]
param([string]$VisualStudio = 'D:\TOOL\VisualStudio\VisualStudio')
$ErrorActionPreference = 'Stop'
$client = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
Set-Location -LiteralPath $client
$work = Join-Path $client 'build\release\tmp'
[void][IO.Directory]::CreateDirectory($work)
& (Join-Path $VisualStudio 'Common7\Tools\Launch-VsDevShell.ps1') -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
$ephemeral = Join-Path $client 'windows\flutter\ephemeral'
$env:PATH = "$ephemeral;$env:PATH"
& cl.exe /nologo /std:c++17 /EHsc /MD /utf-8 /DNOMINMAX "/I$ephemeral" "/I$ephemeral\cpp_client_wrapper\include" "/Fo$work\windows_audio_test.obj" "/Fe$work\windows_audio_test.exe" test\native\windows_audio_test.cpp build\windows\x64\flutter\Release\flutter_wrapper_app.lib "$ephemeral\flutter_windows.dll.lib" user32.lib
if ($LASTEXITCODE) {throw 'Build the Windows Release before running this test.'}
& "$work\windows_audio_test.exe"
if ($LASTEXITCODE) {throw 'Audio lifecycle test failed.'}
