[CmdletBinding()]
param(
    [string]$AndroidSdk = $env:ANDROID_HOME,
    [string]$Java = $env:JAVA_HOME,
    [string]$Compiler = $env:PRISM_ISCC,
    [string]$Redist = $env:PRISM_REDIST,
    [string]$PreviousManifest,
    [string]$PreviousZip,
    [switch]$WindowsOnly,
    [switch]$PackageOnly,
    [switch]$VerifyInstall
)
# Always run in a dedicated PowerShell process. No signing information is
# printed or placed in Gradle files or command line arguments.
$ErrorActionPreference = 'Stop'
if ($PreviousManifest) { $PreviousManifest = (Resolve-Path -LiteralPath $PreviousManifest).Path }
if ($PreviousZip) {
    if (!$PreviousManifest) { throw '-PreviousZip requires -PreviousManifest' }
    $PreviousZip = (Resolve-Path -LiteralPath $PreviousZip).Path
}
if (!$AndroidSdk) { $AndroidSdk = $env:ANDROID_SDK_ROOT }
# Keep an optional credential override out of pub, CMake, Gradle and Inno.
$signingStore = $env:PRISM_STORE
$signingPassword = $env:PRISM_STORE_PASS
$env:PRISM_STORE = $null
$env:PRISM_STORE_PASS = $null
Get-ChildItem Env:PRISM_XFYUN_* | ForEach-Object { [Environment]::SetEnvironmentVariable($_.Name, $null, 'Process') }
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
Set-Location -LiteralPath $root
$env:TEMP = Join-Path $root 'build\release\tmp'
$env:TMP = $env:TEMP
$env:PYTHONDONTWRITEBYTECODE = '1'
$env:PYTHONUTF8 = '1'
$env:JAVA_HOME = $Java
$env:ANDROID_HOME = $AndroidSdk
$env:ANDROID_SDK_ROOT = $AndroidSdk
if (!$env:GRADLE_USER_HOME) { $env:GRADLE_USER_HOME = Join-Path $root 'build\phase1\gradle' }
if (!$env:ANDROID_USER_HOME) { $env:ANDROID_USER_HOME = Join-Path $root 'build\phase1\android-user' }
$env:SKIP_JDK_VERSION_CHECK = '1'
if ($Java) { $env:PATH = "$Java\bin;$env:PATH" }
if ($AndroidSdk) { $env:PATH = "$AndroidSdk\platform-tools;$env:PATH" }
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:DART_SUPPRESS_ANALYTICS = 'true'
$env:PRISM_REDIST = $Redist
$env:PRISM_ISCC = $Compiler
$env:JAVA_TOOL_OPTIONS = '"-Djava.io.tmpdir=' + $env:TEMP + '"'
$proxy = [Uri]$env:HTTPS_PROXY
if ($proxy -and $proxy.Host -and $proxy.IsLoopback) {
    $env:JAVA_TOOL_OPTIONS += " -Dhttp.proxyHost=$($proxy.Host) -Dhttp.proxyPort=$($proxy.Port) -Dhttps.proxyHost=$($proxy.Host) -Dhttps.proxyPort=$($proxy.Port) -Dhttp.nonProxyHosts=localhost|127.*"
}
[void][System.IO.Directory]::CreateDirectory($env:TEMP)
[void][System.IO.Directory]::CreateDirectory((Join-Path $root 'verification\phase6'))
function Invoke-PrismBuildStep {
    param([string]$Name, [string]$Command, [string[]]$Arguments)
    $file = Join-Path $root "verification\phase6\$Name.txt"
    & $Command @Arguments 2>&1 | Tee-Object -FilePath $file
    if ($LASTEXITCODE -ne 0 -and $Name -eq 'release-android' -and
        (Select-String -LiteralPath $file -Pattern 'FileSystemException: .*minifyProdReleaseWithR8.*classes[0-9]*\.dex' -Quiet)) {
        # A transient Windows file lock can outlive R8's previous worker.
        # Retry only this known case and preserve the failed attempt's output.
        Move-Item -LiteralPath $file -Destination (Join-Path $root 'build\release\r8-retry.txt') -Force
        Start-Sleep -Seconds 2
        & $Command @Arguments 2>&1 | Tee-Object -FilePath $file
    }
    if ($LASTEXITCODE -ne 0) { throw "$Name failed with exit code $LASTEXITCODE" }
}
if (-not $PackageOnly) {
    Invoke-PrismBuildStep 'release-deps' 'flutter' @('pub', 'get')
    Invoke-PrismBuildStep 'release-windows' 'flutter' @('build', 'windows', '--release', '--no-pub')
    if (!$WindowsOnly) {
        Invoke-PrismBuildStep 'release-android' 'flutter' @('build', 'apk', '--release', '--flavor', 'prod', '--target', 'lib/main.dart', '--no-pub')
    }
}
$previous = @()
if ($PreviousManifest) { $previous += @('--previous-manifest', $PreviousManifest) }
if ($PreviousZip) { $previous += @('--previous-zip', $PreviousZip) }
try {
    if ($WindowsOnly) {
        Invoke-PrismBuildStep 'release-package' 'python' @('tool/release_package.py', 'windows')
        Invoke-PrismBuildStep 'release-delta' 'python' (@('tool/build_manifest.py', '--windows-only', '--windows-hashes', 'verification/phase6/windows-files.json') + $previous)
    } else {
        $env:PRISM_STORE = $signingStore
        $env:PRISM_STORE_PASS = $signingPassword
        Invoke-PrismBuildStep 'release-package' 'python' (@('tool/release_package.py', 'package') + $previous)
    }
} finally {
    $env:PRISM_STORE = $null
    $env:PRISM_STORE_PASS = $null
    $signingPassword = $null
}
if ($VerifyInstall) {
    Invoke-PrismBuildStep 'release-install' 'python' @('tool/release_package.py', 'install')
}
if (!$WindowsOnly) { Invoke-PrismBuildStep 'release-audit' 'python' @('tool/release_package.py', 'audit') }
