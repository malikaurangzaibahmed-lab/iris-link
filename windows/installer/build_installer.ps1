param(
    [switch]$SkipFlutterBuild
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Resolve-Path (Join-Path $ScriptDir "..\..")
$ReleaseDir = Join-Path $ProjectDir "build\windows\x64\runner\Release"
$OutDir = Join-Path $ProjectDir "build\installer"
$PayloadZip = Join-Path $OutDir "payload.zip"
$SetupExe = Join-Path $OutDir "IRISLink-Setup-0.5.1.exe"

if (-not $SkipFlutterBuild) {
    Push-Location $ProjectDir
    try {
        flutter build windows --release
        if ($LASTEXITCODE -ne 0) {
            throw "flutter build windows --release failed."
        }
    }
    finally {
        Pop-Location
    }
}

if (-not (Test-Path (Join-Path $ReleaseDir "iris_link.exe"))) {
    throw "Release build not found at $ReleaseDir"
}
if (-not (Test-Path (Join-Path $ReleaseDir "iris_link_wake.exe"))) {
    throw "Universal wake agent not found at $ReleaseDir"
}

if (-not (Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}
if (Test-Path $PayloadZip) {
    Remove-Item $PayloadZip -Force
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory(
    $ReleaseDir,
    $PayloadZip,
    [System.IO.Compression.CompressionLevel]::Optimal,
    $false
)

$Csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $Csc)) {
    throw ".NET Framework C# compiler not found at $Csc"
}

$IconPath = Join-Path $ProjectDir "windows\runner\resources\app_icon.ico"
$ManifestPath = Join-Path $ProjectDir "windows\runner\runner.exe.manifest"
$WizardCs = Join-Path $ScriptDir "InstallerWizard.cs"

& $Csc `
    /nologo `
    /target:winexe `
    /platform:x64 `
    /optimize+ `
    /out:$SetupExe `
    /win32icon:$IconPath `
    /win32manifest:$ManifestPath `
    /reference:System.Windows.Forms.dll `
    /reference:System.Drawing.dll `
    /reference:System.IO.Compression.dll `
    /reference:System.IO.Compression.FileSystem.dll `
    "/resource:$PayloadZip,IRISLinkPayload.zip" `
    $WizardCs

if ($LASTEXITCODE -ne 0) {
    throw "Installer compilation failed."
}

Write-Host "Built installer: $SetupExe"
