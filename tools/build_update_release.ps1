#requires -Version 7.2
param(
    [Parameter(Mandatory)][string]$SigningKeyFile,
    [Parameter(Mandatory)][string]$PreviousAndroidApk,
    [string]$ReleaseNotesFile,
    [ValidateRange(1, 3650)][int]$ValidDays = 365,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$SigningKeyFile = (Resolve-Path -LiteralPath $SigningKeyFile).Path
$PreviousAndroidApk = (Resolve-Path -LiteralPath $PreviousAndroidApk).Path
$notes = if ($ReleaseNotesFile) { Get-Content -LiteralPath $ReleaseNotesFile -Raw -Encoding UTF8 } else { '' }

$versionLine = Select-String -LiteralPath (Join-Path $root 'pubspec.yaml') -Pattern '^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$'
if (!$versionLine) { throw 'Expected a stable version and build number in pubspec.yaml.' }
$version = $versionLine.Matches[0].Groups[1].Value
$build = [int]$versionLine.Matches[0].Groups[2].Value
if (!$OutputDirectory) { $OutputDirectory = Join-Path $root "dist/update-v$version" }
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $OutputDirectory) { throw "Output already exists: $OutputDirectory" }

if (!('NeuUpdateReleaseKey' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Security.Cryptography;

public static class NeuUpdateReleaseKey {
    public static string Modulus(string pem) {
        using var rsa = RSA.Create();
        rsa.ImportFromPem(pem);
        var key = rsa.ExportParameters(false);
        if (rsa.KeySize < 2048 || Convert.ToHexString(key.Exponent) != "010001") {
            throw new InvalidOperationException("Use RSA with at least 2048 bits and exponent 65537.");
        }
        return Convert.ToHexString(key.Modulus);
    }

    public static byte[] Sign(string pem, byte[] payload) {
        using var rsa = RSA.Create();
        rsa.ImportFromPem(pem);
        return rsa.SignData(payload, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
    }
}
"@
}
$key = [IO.File]::ReadAllText($SigningKeyFile)
$modulus = [NeuUpdateReleaseKey]::Modulus($key)
$flutter = Join-Path $PSScriptRoot 'flutter.cmd'
foreach ($platform in @('windows', 'apk')) {
    & $flutter build $platform --release "--dart-define=NEU_UPDATE_RSA_MODULUS=$modulus" "--build-name=$version" "--build-number=$build"
    if ($LASTEXITCODE -ne 0) { throw "Flutter build failed: $platform" }
}

$windows = Join-Path $root 'build/windows/x64/runner/Release'
$executable = Join-Path $windows 'NEUBetterPro.exe'
$versionInfo = (Get-Item -LiteralPath $executable).VersionInfo
if ("$($versionInfo.FileMajorPart).$($versionInfo.FileMinorPart).$($versionInfo.FileBuildPart)" -ne $version -or
    $versionInfo.FilePrivatePart -ne $build) {
    throw 'Windows executable version differs from pubspec.yaml.'
}
$apk = Join-Path $root 'build/app/outputs/flutter-apk/app-release.apk'
$buildTools = Get-ChildItem -LiteralPath (Join-Path $root '.tools/android-sdk/build-tools') -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'apksigner.bat') } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (!$buildTools) { throw 'Android build-tools were not found.' }

function Read-ApkMetadata([string]$file) {
    $badging = & (Join-Path $buildTools.FullName 'aapt.exe') dump badging $file
    if ($LASTEXITCODE -ne 0) { throw 'Unable to read APK metadata.' }
    $package = $badging | Select-String "^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'"
    if (!$package) { throw 'APK package metadata is missing.' }
    $signing = & (Join-Path $buildTools.FullName 'apksigner.bat') verify --print-certs $file
    if ($LASTEXITCODE -ne 0) { throw 'APK signature verification failed.' }
    $signers = @($signing | Select-String '^Signer #\d+ certificate SHA-256 digest: ([0-9a-fA-F]{64})$' |
        ForEach-Object { $_.Matches[0].Groups[1].Value.ToLowerInvariant() } | Sort-Object)
    if (!$signers) { throw 'APK signer metadata is missing.' }
    return @{
        package = $package.Matches[0].Groups[1].Value
        build = [int]$package.Matches[0].Groups[2].Value
        version = $package.Matches[0].Groups[3].Value
        signers = ($signers -join ',')
    }
}

# apksigner.bat needs a JDK. Match Gradle's JDK when JAVA_HOME is unset.
if (!$env:JAVA_HOME) {
    $java = Get-Command java.exe -ErrorAction Stop
    $env:JAVA_HOME = Split-Path -Parent (Split-Path -Parent $java.Source)
}
$previous = Read-ApkMetadata $PreviousAndroidApk
$android = Read-ApkMetadata $apk
if ($android.package -ne 'com.neubetterpro.neu_better_pro' -or
    $android.package -ne $previous.package -or $android.signers -ne $previous.signers -or
    $android.build -le $previous.build -or $android.build -ne $build -or
    $android.version -ne $version) {
    throw 'APK package, version, or signing certificate prevents upgrading the previous release.'
}

$parent = Split-Path -Parent $OutputDirectory
[IO.Directory]::CreateDirectory($parent) | Out-Null
$release = Join-Path $parent ('.neu-release-' + [Guid]::NewGuid())
[IO.Directory]::CreateDirectory($release) | Out-Null
$names = [ordered]@{
    windowsSetup = "NEU-Better-$version-x64-installer.exe"
    windowsPortable = "NEU-Better-$version-windows-x64.zip"
    android = "NEU-Better-$version-android.apk"
}

& (Join-Path $PSScriptRoot 'build_windows_installer.ps1') -NoBuild -Version $version -OutputDirectory $release
if (!(Test-Path -LiteralPath (Join-Path $release $names.windowsSetup))) { throw 'Installer was not built.' }
[IO.File]::Copy($apk, (Join-Path $release $names.android))

$zip = [IO.Compression.ZipFile]::Open((Join-Path $release $names.windowsPortable), [IO.Compression.ZipArchiveMode]::Create)
try {
    $files = @($executable, (Join-Path $windows 'data/app.so'), (Join-Path $windows 'data/icudtl.dat'))
    $nativeManifest = Join-Path $windows 'native_assets.json'
    if (Test-Path -LiteralPath $nativeManifest) { $files += $nativeManifest }
    $files += @(Get-ChildItem -LiteralPath $windows -Filter '*.dll' -File | ForEach-Object FullName)
    $files += @(Get-ChildItem -LiteralPath (Join-Path $windows 'data/flutter_assets') -Recurse -File | ForEach-Object FullName)
    foreach ($file in $files) {
        $entry = [IO.Path]::GetRelativePath($windows, $file).Replace('\', '/')
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $file, $entry) | Out-Null
    }
} finally {
    $zip.Dispose()
}

$assets = [ordered]@{}
foreach ($target in $names.Keys) {
    $file = Get-Item -LiteralPath (Join-Path $release $names[$target])
    $assets[$target] = @{
        name = $file.Name
        size = $file.Length
        sha256 = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
}
$manifest = @{
    schema = 1
    repository = 'YYiLiC9/NEU-Better'
    version = $version
    androidBuild = $build
    expiresAt = [DateTime]::UtcNow.AddDays($ValidDays).ToString('o')
    notes = $notes
    assets = $assets
}
$payload = [Text.Encoding]::UTF8.GetBytes(($manifest | ConvertTo-Json -Depth 5 -Compress))
if ($payload.Length -gt 180KB) { throw 'Update manifest is too large.' }
$wrapper = @{
    payload = [Convert]::ToBase64String($payload)
    signature = [Convert]::ToBase64String([NeuUpdateReleaseKey]::Sign($key, $payload))
}
[IO.File]::WriteAllText((Join-Path $release 'neu-better-update.json'), (
    $wrapper | ConvertTo-Json -Compress
))
[IO.Directory]::Move($release, $OutputDirectory)
Write-Host "Prepared all assets for GitHub release v$version in $OutputDirectory."
