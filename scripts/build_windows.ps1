[CmdletBinding()]
param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",
    [string]$OutputDirectory = ""
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root "app"
if ($env:OS -ne "Windows_NT") { throw "Run this script on Windows." }
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $Root "dist" }
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)

function Invoke-Checked {
    param([string]$Command, [string[]]$Arguments = @())
    Write-Host (" > " + $Command + " " + ($Arguments -join " "))
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command exited with code $LASTEXITCODE"
    }
}

foreach ($tool in @("flutter", "cargo", "dart")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool is required on PATH. Install Flutter stable, Rust stable and Visual Studio C++ desktop development tools."
    }
}

Push-Location $Root
try {
    Invoke-Checked -Command "flutter" -Arguments @("config", "--enable-windows-desktop")
    Invoke-Checked -Command "flutter" -Arguments @("doctor", "-v")
    if (-not (Get-Command flutter_rust_bridge_codegen -ErrorAction SilentlyContinue)) {
        Invoke-Checked -Command "cargo" -Arguments @("install", "flutter_rust_bridge_codegen", "--version", "2.13.0", "--locked")
        $env:Path = "$(Join-Path $env:USERPROFILE '.cargo\bin');$env:Path"
    }
    Push-Location (Join-Path $Root "rust")
    try {
        Invoke-Checked -Command "cargo" -Arguments @("test", "--workspace")
    } finally { Pop-Location }

    Push-Location $App
    try {
        if (-not (Test-Path "windows/CMakeLists.txt")) {
            Invoke-Checked -Command "flutter" -Arguments @("create", "--project-name", "fresh_builder", "--org", "com.freshstl", "--platforms=windows", ".")
        }
        Invoke-Checked -Command "flutter" -Arguments @("pub", "get")
        if (-not (Test-Path "hook") -and -not (Test-Path "rust_builder")) {
            Invoke-Checked -Command "flutter_rust_bridge_codegen" -Arguments @("integrate", "--integration-backend", "native-assets")
        }
        Invoke-Checked -Command "flutter_rust_bridge_codegen" -Arguments @("generate")
        Invoke-Checked -Command "flutter" -Arguments @("pub", "get")
        Push-Location "rust"
        try {
            Invoke-Checked -Command "cargo" -Arguments @("test")
        } finally { Pop-Location }
        Invoke-Checked -Command "flutter" -Arguments @("analyze")
        Invoke-Checked -Command "flutter" -Arguments @("test")
        Invoke-Checked -Command "flutter" -Arguments @("build", "windows", "--$($Configuration.ToLowerInvariant())")
        
        # Flutter's current Windows runner includes the architecture in its path.
        $Runner = Join-Path $App "build/windows/x64/runner/$Configuration"
        if (-not (Test-Path (Join-Path $Runner "fresh_builder.exe"))) {
            $Runner = Join-Path $App "build/windows/runner/$Configuration"
        }
        if (-not (Test-Path (Join-Path $Runner "fresh_builder.exe"))) {
            throw "Build completed but fresh_builder.exe was not found in the expected runner folder."
        }
        if (-not (Test-Path (Join-Path $Runner "flutter_windows.dll")) -or -not (Test-Path (Join-Path $Runner "data"))) {
            throw "Windows bundle is incomplete: Flutter runtime or data directory is missing."
        }
        New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
        $Zip = Join-Path $OutputDirectory "FreshBuilder-Windows-x64-$Configuration.zip"
        Compress-Archive -Path (Join-Path $Runner "*") -DestinationPath $Zip -Force
        Write-Host "Windows bundle: $Zip"
        Write-Host "SHA256: $((Get-FileHash -Path $Zip -Algorithm SHA256).Hash)"
        Write-Host "Extract the entire ZIP before launching fresh_builder.exe. Runtime smoke tests are still required."
    } finally { Pop-Location }
} finally { Pop-Location }
