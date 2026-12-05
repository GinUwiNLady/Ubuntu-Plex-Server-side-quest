# Automatically uses the folder where this script is saved
$WorkDir      = $PSScriptRoot
$SourceFolder = $WorkDir
$StagingDir   = Join-Path $WorkDir "Ready"
$TvRoot       = "G:\TV"
$MoviesRoot   = "G:\Movies"
$HandBrakeCLI = Join-Path $WorkDir "HandBrakeCLI.exe"

if (Test-Path (Join-Path $WorkDir "Raw")) {
    $SourceFolder = Join-Path $WorkDir "Raw"
}

if (-not (Test-Path $StagingDir)) {
    New-Item -ItemType Directory -Force -Path $StagingDir | Out-Null
}

$Files = Get-ChildItem -Path $SourceFolder -Filter "*.mkv" | Sort-Object Name

if ($Files.Count -eq 0) {
    Write-Host "No .mkv files found in $SourceFolder" -ForegroundColor Yellow
    pause
    exit
}

Write-Host "`nFound $($Files.Count) file(s) in ${SourceFolder}:" -ForegroundColor Cyan
$Files | ForEach-Object { Write-Host "  - $($_.Name)" }

# 1. Select Media Type (TV Show vs Movie)
Write-Host "`nSelect Media Library Type:" -ForegroundColor Cyan
Write-Host "  [1] TV Show -> $TvRoot"
Write-Host "  [2] Movie   -> $MoviesRoot"
$MediaChoice = Read-Host "Enter choice (1 or 2)"

# 2. Select Disc Type (DVD vs Blu-ray)
Write-Host "`nSelect Disc Source Type:" -ForegroundColor Cyan
Write-Host "  [1] DVD (480p)      -> Preset: HQ 480p30 Surround (RF 19, up to 60fps)"
Write-Host "  [2] Blu-ray (1080p) -> Preset: HQ 1080p30 Surround (RF 20, up to 60fps)"
$DiscChoice = Read-Host "Enter choice (1 or 2)"

if ($DiscChoice -eq "2") {
    $HbPreset  = "HQ 1080p30 Surround"
    $HbQuality = 20
    $DiscLabel = "Blu-ray (1080p)"
} else {
    $HbPreset  = "HQ 480p30 Surround"
    $HbQuality = 19
    $DiscLabel = "DVD (480p)"
}

$JobList = @()

if ($MediaChoice -eq "2") {
    # --- MOVIE MODE ---
    $MovieTitle  = (Read-Host "`nEnter Movie Title (e.g. Inception)").Trim()
    $ReleaseYear = (Read-Host "Enter Release Year (e.g. 2010)").Trim()
    $MovieFolder = "{0} ({1})" -f $MovieTitle, $ReleaseYear
    $DestFolder  = Join-Path $MoviesRoot $MovieFolder

    if (-not (Test-Path $DestFolder)) {
        New-Item -ItemType Directory -Force -Path $DestFolder | Out-Null
    }

    $Index = 1
    foreach ($File in $Files) {
        if ($Index -eq 1) {
            $NewName      = "{0}.mkv" -f $MovieFolder
            $TargetFolder = $DestFolder
        } else {
            $TargetFolder = Join-Path $DestFolder "Featurettes"
            if (-not (Test-Path $TargetFolder)) {
                New-Item -ItemType Directory -Force -Path $TargetFolder | Out-Null
            }
            $NewName = "{0} - Featurette {1:D2}.mkv" -f $MovieFolder, ($Index - 1)
        }

        $JobList += [PSCustomObject]@{
            OldName     = $File.Name
            NewName     = $NewName
            SourcePath  = $File.FullName
            StagingPath = Join-Path $StagingDir $NewName
            DestPath    = Join-Path $TargetFolder $NewName
        }
        $Index++
    }
} else {
    # --- TV SHOW MODE ---
    $ShowFolder = Read-Host "`nEnter TV Show folder name in G:\TV (e.g. Dr. Quinn, Medicine Woman (1993))"
    $ShowTitle  = ($ShowFolder -replace '\s*\(\d{4}\)\s*$', '').Trim()
    $PlexBase   = Join-Path $TvRoot $ShowFolder

    $Season  = [int](Read-Host "Enter Season number (e.g. 1 for Season 01, 0 for Specials)")
    $StartEp = [int](Read-Host "Enter STARTING Episode number for the first file (e.g. 1)")

    $SeasonFolder = "Season {0:D2}" -f $Season
    $DestFolder   = Join-Path $PlexBase $SeasonFolder

    if (-not (Test-Path $DestFolder)) {
        New-Item -ItemType Directory -Force -Path $DestFolder | Out-Null
    }

    $CurrentEp = $StartEp
    foreach ($File in $Files) {
        $NewName = "{0} - S{1:D2}E{2:D2}.mkv" -f $ShowTitle, $Season, $CurrentEp
        $JobList += [PSCustomObject]@{
            OldName     = $File.Name
            NewName     = $NewName
            SourcePath  = $File.FullName
            StagingPath = Join-Path $StagingDir $NewName
            DestPath    = Join-Path $DestFolder $NewName
        }
        $CurrentEp++
    }
}

Write-Host "`nMode: $DiscLabel | Preset: $HbPreset (RF $HbQuality | Peak 60fps)" -ForegroundColor Magenta
Write-Host "Preview of Rename + Local Encode + Move -> $DestFolder" -ForegroundColor Yellow
$JobList | Format-Table OldName, NewName -AutoSize

$Confirm = Read-Host "Start encoding and moving to Plex? (Y/N)"
if ($Confirm -ne "Y" -and $Confirm -ne "y") {
    Write-Host "Cancelled." -ForegroundColor Red
    pause
    exit
}

foreach ($Job in $JobList) {
    Write-Host "`nEncoding $($Job.NewName) [$DiscLabel] locally..." -ForegroundColor Cyan

    & $HandBrakeCLI `
        -i "$($Job.SourcePath)" `
        -o "$($Job.StagingPath)" `
        --preset "$HbPreset" `
        --rate 60 --pfr `
        --encoder x264 `
        --encoder-preset slow `
        --quality $HbQuality `
        --aencoder copy `
        --audio-fallback ac3 `
        --all-audio

    if ($LASTEXITCODE -eq 0 -and (Test-Path $Job.StagingPath)) {
        Write-Host "Moving $($Job.NewName) to $($Job.DestPath)..." -ForegroundColor Cyan
        Move-Item -Path $Job.StagingPath -Destination $Job.DestPath -Force
        if (Test-Path $Job.DestPath) {
            Remove-Item -Path $Job.SourcePath -Force
            Write-Host "Completed & cleaned raw file -> $($Job.DestPath)" -ForegroundColor Green
        }
    } else {
        Write-Host "WARNING: Encoding failed for $($Job.OldName). Raw file was kept." -ForegroundColor Red
    }
}

Write-Host "`nAll files from this disc are compressed and on your Plex server!" -ForegroundColor Green
pause
