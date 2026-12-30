$ErrorActionPreference = 'Stop'
$job = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'task.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$installDir = (Get-Item -LiteralPath (Split-Path -LiteralPath $job.exe)).FullName
$resultFile = Join-Path (Split-Path -Parent $PSScriptRoot) 'result.json'
$stage = Join-Path $PSScriptRoot 'stage'
$backup = Join-Path $PSScriptRoot 'backup'
$prepared = Join-Path $PSScriptRoot 'prepared'
$accepted = Join-Path $PSScriptRoot 'accepted'
$prepareFailed = Join-Path $PSScriptRoot 'prepare-failed'
$token = [string]$job.token
$applied = [Collections.Generic.List[object]]::new()
$restart = $false
$keepRecovery = $false
$appExited = $false
$handedOff = $false

function Write-Result([string]$code, [string]$message) {
    [IO.File]::WriteAllText($resultFile, (@{ code = $code; message = $message } | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
}

function Assert-RegularPath([string]$path) {
    if ((Test-Path -LiteralPath $path) -and
        ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Update path is a junction or symbolic link: $path"
    }
}

function Get-PackageHash([string]$path) {
    $digest = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($path)
    try {
        return [BitConverter]::ToString($digest.ComputeHash($stream)).Replace('-', '')
    } finally {
        $stream.Dispose()
        $digest.Dispose()
    }
}

function Expand-ApplicationBundle {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Directory]::CreateDirectory($stage) | Out-Null
    $zip = [IO.Compression.ZipFile]::OpenRead($job.asset)
    $files = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName.Replace('\', '/')
            if ($name.EndsWith('/')) { continue }
            $segments = $name.Split('/')
            foreach ($segment in $segments) {
                if (!$segment -or $segment -in @('.', '..') -or
                    $segment.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
                    $segment.EndsWith('.') -or $segment.EndsWith(' ')) {
                    throw "Invalid archive path: $name"
                }
            }
            if ($name -notmatch '^(NEUBetterPro\.exe|native_assets\.json|[^/]+\.dll|data/(app\.so|icudtl\.dat|flutter_assets/.+))$') {
                throw "Unexpected archive file: $name"
            }
            if (!$files.Add($name)) { throw "Duplicate archive file: $name" }
            $path = Join-Path $stage $name
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path)) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $path)
        }
    } finally {
        $zip.Dispose()
    }
    foreach ($required in @('NEUBetterPro.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat')) {
        if (!$files.Contains($required)) { throw "Missing application file: $required" }
    }
    if (!(Test-Path -LiteralPath (Join-Path $stage 'data/flutter_assets') -PathType Container)) {
        throw 'Missing Flutter assets'
    }
    return ,$files
}

function Copy-FileWithRetry([string]$source, [string]$target) {
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        try {
            [IO.File]::Copy($source, $target, $true)
            return
        } catch {
            if ($attempt -eq 4) { throw }
            Start-Sleep -Milliseconds 400
        }
    }
}

function Install-ApplicationBundle($files) {
    foreach ($name in ($files | Sort-Object)) {
        $target = Join-Path $installDir $name
        $folder = $installDir
        foreach ($segment in $name.Split('/')) {
            $folder = Join-Path $folder $segment
            Assert-RegularPath $folder
        }
        $source = Join-Path $stage $name
        $saved = Join-Path $backup $name
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target)) | Out-Null
        if ([IO.File]::Exists($target)) {
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($saved)) | Out-Null
            Copy-FileWithRetry $target $saved
        }
        $incoming = Join-Path ([IO.Path]::GetDirectoryName($target)) ('.neu-update-' + [Guid]::NewGuid())
        try {
            Copy-FileWithRetry $source $incoming
            $replaced = $false
            for ($attempt = 1; $attempt -le 4; $attempt++) {
                try {
                    if ([IO.File]::Exists($saved)) {
                        [IO.File]::Replace($incoming, $target, [System.Management.Automation.Language.NullString]::Value)
                    } else {
                        [IO.File]::Move($incoming, $target)
                    }
                    $replaced = $true
                    break
                } catch {
                    if ($attempt -eq 4) { throw }
                    Start-Sleep -Milliseconds 400
                }
            }
            if ($replaced) {
                $applied.Add(@{ target = $target; saved = $saved })
            }
        } finally {
            [IO.File]::Delete($incoming)
        }
    }
    $assetsRoot = Join-Path $installDir 'data\flutter_assets'
    if (Test-Path -LiteralPath $assetsRoot -PathType Container) {
        $assetsRoot = (Get-Item -LiteralPath $assetsRoot).FullName
        foreach ($existing in (Get-ChildItem -LiteralPath $assetsRoot -Recurse -File -Force)) {
            try {
                if (($existing.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
                $rel = $existing.FullName.Substring($assetsRoot.Length + 1).Replace('\', '/')
                if (!$files.Contains("data/flutter_assets/$rel")) {
                    Remove-Item -LiteralPath $existing.FullName -Force -ErrorAction Stop
                }
            } catch {}
        }
        foreach ($subDir in (Get-ChildItem -LiteralPath $assetsRoot -Recurse -Directory -Force | Sort-Object FullName -Descending)) {
            try {
                if (!(Get-ChildItem -LiteralPath $subDir.FullName -Force)) {
                    Remove-Item -LiteralPath $subDir.FullName -Force -ErrorAction Stop
                }
            } catch {}
        }
    }
}

try {
    if ($token.Length -ne 32) { throw 'Invalid update token' }
    if ([string]$job.sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'Update package has no valid SHA-256 digest' }
    if (!$job.exe -or [IO.Path]::GetFileName($job.exe) -ine 'NEUBetterPro.exe') {
        throw "Unexpected target executable: $($job.exe)"
    }
    if (![IO.File]::Exists($job.asset)) { throw 'Update package not found' }
    if ([IO.FileInfo]::new($job.asset).Length -ne $job.size -or
        (Get-PackageHash $job.asset) -ine $job.sha256) {
        throw 'Update package verification failed'
    }
    if ($job.setup) {
        if ($job.asset -notlike '*.exe') { throw 'Setup update requires an installer exe package' }
    } else {
        if ($job.asset -notlike '*.zip') { throw 'Portable update requires a zip package' }
        $files = Expand-ApplicationBundle
    }
    if ($job.handshake) {
        [IO.File]::WriteAllText($prepared, $token, [Text.UTF8Encoding]::new($false))
        $deadline = [DateTime]::UtcNow.AddSeconds(20)
        while (!$handedOff) {
            if ([IO.File]::Exists($accepted) -and
                ([IO.File]::ReadAllText($accepted)).Trim() -eq $token) {
                $handedOff = $true
                break
            }
            if ([DateTime]::UtcNow -ge $deadline) { throw 'Application did not complete update handoff.' }
            Start-Sleep -Milliseconds 100
        }
    }
    if (Get-Process -Id $job.pid -ErrorAction SilentlyContinue) {
        try {
            Wait-Process -Id $job.pid -Timeout 30 -ErrorAction Stop
        } catch {
            throw 'Application process did not exit in time for update.'
        }
    }
    $appExited = $true
    $restart = $true
    if ($job.setup) {
        $logPath = Join-Path $PSScriptRoot 'installer.log'
        $installer = Start-Process -FilePath $job.asset -ArgumentList @(
            '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NOCANCEL', '/SP-',
            '/NORESTART', '/NEUUPDATE', ('/DIR="' + $installDir + '"'),
            ('/LOG="' + $logPath + '"')
        ) -WindowStyle Hidden -Wait -PassThru
        if ($installer.ExitCode -eq 0) {
            Write-Result 'success' 'Windows update installed.'
        } elseif ($installer.ExitCode -eq 2) {
            Write-Result 'cancelled' 'Windows update was cancelled.'
        } else {
            throw "Installer exited with code $($installer.ExitCode)"
        }
    } else {
        Install-ApplicationBundle $files
        Write-Result 'success' 'Windows update installed.'
    }
} catch {
    $failure = $_.Exception.Message
    $preparationFailed = $job.handshake -and !$handedOff
    if ($preparationFailed) {
        [IO.File]::WriteAllText($prepareFailed, $failure, [Text.UTF8Encoding]::new($false))
    }
    for ($i = $applied.Count - 1; $i -ge 0; $i--) {
        $entry = $applied[$i]
        try {
            if ([IO.File]::Exists($entry.saved)) {
                Copy-FileWithRetry $entry.saved $entry.target
            } elseif ([IO.File]::Exists($entry.target)) {
                [IO.File]::Delete($entry.target)
            }
        } catch {
            $keepRecovery = $true
        }
    }
    if ($keepRecovery) {
        $failure += " Automatic rollback failed. Backup folder: $backup"
    }
    $restart = ($appExited -and !$keepRecovery)
    if (!$preparationFailed) { Write-Result 'failed' "Windows update failed: $failure" }
} finally {
    if ($restart) {
        try {
            Start-Process -FilePath $job.exe -WorkingDirectory $installDir -WindowStyle Normal
        } catch {}
    }
    if (!$keepRecovery) {
        foreach ($entry in @($stage, $backup)) {
            $path = [IO.Path]::GetFullPath($entry)
            if (!$path.StartsWith($PSScriptRoot + '\', [StringComparison]::OrdinalIgnoreCase)) { continue }
            try {
                Assert-RegularPath $path
                if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
            } catch {}
        }
    }
}
