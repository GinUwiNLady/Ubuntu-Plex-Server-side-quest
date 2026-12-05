# Automatically uses the folder where this script is saved
$WorkDir      = $PSScriptRoot
$SourceFolder = $WorkDir
$PlexBase     = "G:\TV\Dr. Quinn, Medicine Woman (1993)"
$HandBrakeCLI = Join-Path $WorkDir "HandBrakeCLI.exe"

# If you put raw rips inside a "Raw" subfolder, use that automatically
if (Test-Path (Join-Path $WorkDir "Raw")) {
    $SourceFolder = Join-Path $WorkDir "Raw"
}

if (-not (Test-Path $HandBrakeCLI)) {
    Write-Host "ERROR: HandBrakeCLI.exe not found in $WorkDir" -ForegroundColor Red
    Write-Host "Place HandBrakeCLI.exe in the same folder as this script." -ForegroundColor Yellow
    pause
    exit
}

$Files = Get-ChildItem -Path $SourceFolder -Filter "*.mkv" | Sort-Object Name

if ($Files.Count -eq 0) {
    Write-Host "No .mkv files found in $SourceFolder" -ForegroundColor Yellow
    pause
    exit
}

Write-Host "`nFound $($Files.Count) file(s) in ${SourceFolder}:" -ForegroundColor Cyan
$Files | ForEach-Object { Write-Host "  - $($_.Name)" }

$Season  = [int](Read-Host "`nEnter Season number (e.g. 1 for Season 01, 0 for Movies/Specials)")
$StartEp = [int](Read-Host "Enter STARTING Episode number for the first file (e.g. 1)")

$SeasonFolder = "Season {0:D2}" -f $Season
$DestFolder   = Join-Path $PlexBase $SeasonFolder

if (-not (Test-Path $DestFolder)) {
    New-Item -ItemType Directory -Force -Path $DestFolder | Out-Null
}

$CurrentEp = $StartEp
$JobList   = @()

foreach ($File in $Files) {
    $NewName = "Dr. Quinn, Medicine Woman - S{0:D2}E{1:D2}.mkv" -f $Season, $CurrentEp
    $JobList += [PSCustomObject]@{
        OldName    = $File.Name
        NewName    = $NewName
        SourcePath = $File.FullName
        DestPath   = Join-Path $DestFolder $NewName
    }
    $CurrentEp++
}

Write-Host "`nPreview of Rename + Compress -> $DestFolder" -ForegroundColor Yellow
$JobList | Format-Table OldName, NewName -AutoSize

$Confirm = Read-Host "Start encoding and moving to G:\TV? (Y/N)"
if ($Confirm -ne "Y" -and $Confirm -ne "y") {
    Write-Host "Cancelled." -ForegroundColor Red
    pause
    exit
}

foreach ($Job in $JobList) {
    Write-Host "`nEncoding $($Job.NewName)..." -ForegroundColor Cyan

    & $HandBrakeCLI `
        -i "$($Job.SourcePath)" `
        -o "$($Job.DestPath)" `
        --preset "HQ 480p30 Surround" `
        --encoder x264 `
        --encoder-preset slow `
        --quality 19 `
        --aencoder copy:ac3 `
        --audio-fallback ac3 `
        --all-audio `
        --all-subtitles

    if ($LASTEXITCODE -eq 0 -and (Test-Path $Job.DestPath)) {
        Remove-Item -Path $Job.SourcePath -Force
        Write-Host "Completed & cleaned raw file -> $($Job.DestPath)" -ForegroundColor Green
    } else {
        Write-Host "WARNING: Encoding failed for $($Job.OldName). Raw file was kept." -ForegroundColor Red
    }
}

Write-Host "`nAll episodes from this disc are compressed and on your Plex server!" -ForegroundColor Green
pause
