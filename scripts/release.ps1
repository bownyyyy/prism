[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Version,
    [switch]$DryRun,
    [switch]$Push
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Invoke-ReleaseGit {
    & git @args
    if ($LASTEXITCODE -ne 0) { throw "git $($args[0]) failed" }
}

function Set-ReleaseField([string]$Text, [string]$Pattern, [string]$Replacement) {
    $regex = [regex]::new($Pattern)
    if ($regex.Matches($Text).Count -ne 1) { throw "Expected one field matching $Pattern" }
    return $regex.Replace($Text, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $Replacement })
}

function Test-ReleaseSecrets {
    & python scripts/check_secrets.py
    if ($LASTEXITCODE -ne 0) { throw 'Release blocked by the secret guard.' }
}

Push-Location -LiteralPath (Join-Path $PSScriptRoot '..')
try {
    if ($DryRun -and $Push) { throw 'Choose either -DryRun or -Push.' }
    if (Invoke-ReleaseGit status --porcelain=v1 --untracked-files=all) { throw 'The Git tree must be clean.' }
    $branch = Invoke-ReleaseGit branch --show-current
    if (!$branch) { throw 'Select a release branch before tagging.' }
    if ($Push -and $branch -cne 'main') { throw '-Push requires main to be checked out.' }
    if ($Version -cnotmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)\z') {
        throw 'Use X.Y.Z with minor and patch in the range 0 to 99.'
    }
    $build = [long]$Matches[1] * 10000 + [int]$Matches[2] * 100 + [int]$Matches[3]
    if ($build -le 0 -or $build -gt 2100000000) { throw 'Outside the Android versionCode range.' }
    $tag = "v$Version"
    if (Invoke-ReleaseGit tag --list $tag) { throw "$tag already exists." }

    $pubspec = 'client/pubspec.yaml'
    $constants = 'client/lib/core/constants.dart'
    $package = 'server/package.json'
    $changelog = 'CHANGELOG.md'
    $files = @($pubspec, $constants, $package, $changelog)
    $before = @{}
    $after = @{}
    foreach ($file in $files) {
        $before[$file] = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $file).Path)
    }
    $current = [regex]::Match($before[$pubspec], '(?m)^version: (\d+\.\d+\.\d+)\+(\d+)(?=\r?$)')
    if (!$current.Success -or $build -le [long]$current.Groups[2].Value) {
        throw 'The new build must be greater than the current pubspec build.'
    }
    $after[$pubspec] = Set-ReleaseField $before[$pubspec] '(?m)^version: [^\r\n]+' "version: $Version+$build"
    $updated = Set-ReleaseField $before[$constants] "static const String version = '[^']+';" "static const String version = '$Version';"
    $after[$constants] = Set-ReleaseField $updated 'static const int build = \d+;' "static const int build = $build;"
    $after[$package] = Set-ReleaseField $before[$package] '(?m)^  "version": "[^"]+"' ('  "version": "' + $Version + '"')
    $newline = if ($before[$changelog].Contains("`r`n")) { "`r`n" } else { "`n" }
    $heading = "## [$Version] - $(Get-Date -Format yyyy-MM-dd)"
    $after[$changelog] = Set-ReleaseField $before[$changelog] '(?m)^## \[Unreleased\](?=\r?$)' "## [Unreleased]$newline$newline$heading"

    Write-Output "$branch -> $tag (build $build)"
    Write-Output "$heading"
    if ($DryRun) {
        Test-ReleaseSecrets
        Write-Output "Dry run complete. Would update $($files -join ', '), commit and annotate $tag."
    } else {
        $encoding = [Text.UTF8Encoding]::new($false)
        try {
            foreach ($file in $files) {
                [IO.File]::WriteAllText((Resolve-Path -LiteralPath $file).Path, $after[$file], $encoding)
            }
            Test-ReleaseSecrets
            Invoke-ReleaseGit add -- @files
            Invoke-ReleaseGit diff --cached --check
            Invoke-ReleaseGit commit -m "chore(release): $tag" -- @files
        } catch {
            # Only undo the four release edits, and only while they still
            # contain the bytes this invocation wrote.
            foreach ($file in $files) {
                $path = (Resolve-Path -LiteralPath $file).Path
                if ([IO.File]::ReadAllText($path) -ceq $after[$file]) {
                    Invoke-ReleaseGit restore --staged -- $file
                    [IO.File]::WriteAllText($path, $before[$file], $encoding)
                }
            }
            throw
        }
        Invoke-ReleaseGit tag -a $tag -m "Prism $tag"
    }
    Write-Output 'git push origin main --follow-tags'
    if ($Push) { Invoke-ReleaseGit push origin main --follow-tags }
} finally {
    Pop-Location
}
