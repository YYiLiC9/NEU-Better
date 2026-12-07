$ErrorActionPreference = 'Stop'
$job = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'task.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$installDir = Split-Path -LiteralPath $job.exe
$resultFile = Join-Path (Split-Path -Parent $PSScriptRoot) 'result.json'
$stage = Join-Path $PSScriptRoot 'stage'
$backup = Join-Path $PSScriptRoot 'backup'
$prepared = Join-Path $PSScriptRoot 'prepared'
$accepted = Join-Path $PSScriptRoot 'accepted'
$prepareFailed = Join-Path $PSScriptRoot 'prepare-failed'
$applied = [Collections.Generic.List[object]]::new()
$restart = $false
$keepRecovery = $false

function Write-Result([string]$message) {
    [IO.File]::WriteAllText($resultFile, (@{ message = $message } | ConvertTo-Json -Compress))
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
    return $files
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
            [IO.File]::Copy($target, $saved)
        }
        $incoming = Join-Path ([IO.Path]::GetDirectoryName($target)) ('.neu-update-' + [Guid]::NewGuid())
        try {
            [IO.File]::Copy($source, $incoming)
            if ([IO.File]::Exists($saved)) {
                [IO.File]::Replace($incoming, $target, [System.Management.Automation.Language.NullString]::Value)
            } else {
                [IO.File]::Move($incoming, $target)
            }
            $applied.Add(@{ target = $target; saved = $saved })
        } finally {
            [IO.File]::Delete($incoming)
        }
    }
}

try {
    if ([IO.FileInfo]::new($job.asset).Length -ne $job.size -or
        (Get-PackageHash $job.asset) -ine $job.sha256) {
        throw 'Update package verification failed'
    }
    if (!$job.setup) { $files = Expand-ApplicationBundle }
    if ($job.handshake) {
        [IO.File]::WriteAllText($prepared, '')
        $deadline = [DateTime]::UtcNow.AddSeconds(20)
        while (!(Test-Path -LiteralPath $accepted)) {
            if ([DateTime]::UtcNow -ge $deadline) { throw 'Application did not complete update handoff.' }
            Start-Sleep -Milliseconds 100
        }
    }
    if (Get-Process -Id $job.pid -ErrorAction SilentlyContinue) {
        try {
            Wait-Process -Id $job.pid -Timeout 30 -ErrorAction Stop
        } catch {
            $restart = $false
            throw
        }
    }
    $restart = $true
    if ($job.setup) {
        $installer = Start-Process -FilePath $job.asset -ArgumentList @(
            '/NEUUPDATE', ('/DIR="' + $installDir + '"'), '/NORESTART'
        ) -WindowStyle Normal -Wait -PassThru
        if ($installer.ExitCode -eq 0) {
            $restart = $false
        } elseif ($installer.ExitCode -eq 2) {
            Write-Result 'Windows update was cancelled.'
        } else {
            throw "Installer exited with code $($installer.ExitCode)"
        }
    } else {
        Install-ApplicationBundle $files
        Write-Result 'Windows update installed.'
    }
} catch {
    $failure = $_.Exception.Message
    $preparationFailed = $job.handshake -and !(Test-Path -LiteralPath $accepted)
    if ($preparationFailed) {
        [IO.File]::WriteAllText($prepareFailed, $failure)
    }
    for ($i = $applied.Count - 1; $i -ge 0; $i--) {
        $entry = $applied[$i]
        try {
            if ([IO.File]::Exists($entry.saved)) {
                [IO.File]::Copy($entry.saved, $entry.target, $true)
            } else {
                [IO.File]::Delete($entry.target)
            }
        } catch {
            $keepRecovery = $true
            $restart = $false
        }
    }
    if ($keepRecovery) { $failure += " Backup: $backup" }
    if (!$preparationFailed) { Write-Result "Windows update failed: $failure" }
} finally {
    if ($restart) { Start-Process -FilePath $job.exe -WorkingDirectory $installDir -WindowStyle Normal }
    if (!$keepRecovery) {
        foreach ($entry in @($stage, $backup)) {
            $path = [IO.Path]::GetFullPath($entry)
            if (!$path.StartsWith($PSScriptRoot + '\', [StringComparison]::OrdinalIgnoreCase)) { continue }
            Assert-RegularPath $path
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
        }
    }
}
