<#
  Turn a Windows Server 2022 (or Windows 10/11) VM into the SupportBridge
  Windows build runner (SupportBridge.exe + .msi), registered to the fork as a
  GitHub self-hosted runner with the label "supportbridge-windows".

  Run in an *elevated* PowerShell on the build VM:
    Set-ExecutionPolicy -Scope Process Bypass -Force
    .\setup-windows-runner.ps1 -RepoUrl https://github.com/TechSlideITS/rustdesk -Token <RUNNER_TOKEN>

  RUNNER_TOKEN: fork -> Settings -> Actions -> Runners -> New self-hosted runner
  -> Windows -> copy the value after "--token" (valid for 1 hour).

  Installs what GitHub's own windows-2022 image provides for the RustDesk build:
  Git (incl. bash + coreutils), Python 3 (+ python3 alias), PowerShell 7,
  Visual Studio 2022 Build Tools (C++ desktop, VS 2019 v142 toolset, ATL,
  Windows SDK), 7-Zip, jq, .NET 8 SDK, NuGet, rustup. LLVM, Flutter, vcpkg and the Rust toolchain itself are
  installed by the workflow. Safe to re-run; a reboot is needed once after the
  Visual Studio install.
#>
param(
  [Parameter(Mandatory = $true)][string]$RepoUrl,
  [Parameter(Mandatory = $true)][string]$Token,
  [string]$Label = "supportbridge-windows",
  [string]$RunnerDir = "C:\actions-runner",
  [string]$PythonVersion = "3.12.8"
)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # makes Invoke-WebRequest much faster
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
      [Security.Principal.WindowsBuiltInRole]::Administrator)) { throw "Run this in an elevated (Administrator) PowerShell." }

$dl = "C:\sb-setup"; New-Item -ItemType Directory -Force -Path $dl | Out-Null
function Get-File($url, $name) { $p = Join-Path $dl $name; if (-not (Test-Path $p)) { Invoke-WebRequest -UseBasicParsing $url -OutFile $p }; return $p }
function Add-MachinePath($dir) {
  $cur = [Environment]::GetEnvironmentVariable("Path", "Machine")
  if (($cur -split ";") -notcontains $dir) { [Environment]::SetEnvironmentVariable("Path", "$cur;$dir", "Machine") }
  if (($env:Path -split ";") -notcontains $dir) { $env:Path = "$env:Path;$dir" }
}
function Get-LatestAsset($repo, $pattern) {
  $rel = Invoke-RestMethod -UseBasicParsing "https://api.github.com/repos/$repo/releases/latest" -Headers @{ "User-Agent" = "sb-setup" }
  $a = $rel.assets | Where-Object { $_.name -match $pattern } | Select-Object -First 1
  if (-not $a) { throw "no asset matching $pattern in $repo" }
  return $a
}

Write-Host "== 1/9 long paths (Flutter/vcpkg need them)"
New-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" -Name LongPathsEnabled -Value 1 -PropertyType DWORD -Force | Out-Null

Write-Host "== 2/9 Git for Windows (git, bash, sha256sum on PATH)"
if (-not (Test-Path "C:\Program Files\Git\cmd\git.exe")) {
  $a = Get-LatestAsset "git-for-windows/git" '^Git-[\d.]+-64-bit\.exe$'
  $exe = Get-File $a.browser_download_url $a.name
  Start-Process $exe -Wait -ArgumentList '/VERYSILENT', '/NORESTART', '/SUPPRESSMSGBOXES', '/o:PathOption=CmdTools'
}
Add-MachinePath "C:\Program Files\Git\cmd"
Add-MachinePath "C:\Program Files\Git\usr\bin"
& "C:\Program Files\Git\cmd\git.exe" config --system core.longpaths true

Write-Host "== 3/9 Python $PythonVersion (+ python3.exe alias used by RustDesk scripts)"
$pyDir = "C:\Program Files\Python" + ($PythonVersion -replace '^(\d+)\.(\d+).*', '$1$2')
if (-not (Test-Path "$pyDir\python.exe")) {
  $exe = Get-File "https://www.python.org/ftp/python/$PythonVersion/python-$PythonVersion-amd64.exe" "python-installer.exe"
  Start-Process $exe -Wait -ArgumentList '/quiet', 'InstallAllUsers=1', 'PrependPath=1', 'Include_launcher=1', 'Include_test=0'
}
if (-not (Test-Path "$pyDir\python3.exe")) { Copy-Item "$pyDir\python.exe" "$pyDir\python3.exe" }
Add-MachinePath $pyDir; Add-MachinePath "$pyDir\Scripts"

Write-Host "== 4/9 PowerShell 7 (default shell for workflow steps on Windows)"
if (-not (Test-Path "C:\Program Files\PowerShell\7\pwsh.exe")) {
  $a = Get-LatestAsset "PowerShell/PowerShell" '^PowerShell-[\d.]+-win-x64\.msi$'
  $msi = Get-File $a.browser_download_url $a.name
  Start-Process msiexec.exe -Wait -ArgumentList '/i', "`"$msi`"", '/quiet', '/norestart', 'ADD_PATH=1'
}
Add-MachinePath "C:\Program Files\PowerShell\7"

Write-Host "== 5/9 Visual Studio 2022 Build Tools (C++ desktop, ATL, Windows 11 SDK) - takes 15-30 min"
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
# v142 (VS 2019 toolset) is needed by RustDeskTempTopMostWindow's project.
$vsComponents = @(
  'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
  'Microsoft.VisualStudio.ComponentGroup.VC.Tools.142.x86.x64',
  'Microsoft.VisualStudio.Component.VC.ATL',
  'Microsoft.VisualStudio.Component.VC.CMake.Project',
  'Microsoft.VisualStudio.Component.Windows11SDK.22621',
  'Microsoft.Net.Component.4.8.SDK')
$addArgs = $vsComponents | ForEach-Object { '--add', $_ }
$btPath = if (Test-Path $vswhere) { & $vswhere -products Microsoft.VisualStudio.Product.BuildTools -property installationPath | Select-Object -First 1 }
if ($btPath) {
  # Build Tools already installed: make sure the components above are present.
  $installer = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vs_installer.exe"
  $p = Start-Process $installer -Wait -PassThru -ArgumentList (@('modify', '--installPath', "`"$btPath`"", '--quiet', '--norestart') + $addArgs)
} else {
  $exe = Get-File "https://aka.ms/vs/17/release/vs_buildtools.exe" "vs_buildtools.exe"
  $p = Start-Process $exe -Wait -PassThru -ArgumentList (@(
    '--quiet', '--wait', '--norestart', '--nocache',
    '--add', 'Microsoft.VisualStudio.Workload.VCTools', '--includeRecommended') + $addArgs)
}
if ($p.ExitCode -notin 0, 3010) { throw "Visual Studio Build Tools install failed (exit $($p.ExitCode))" }
$vcRoot = if ($btPath) { $btPath } else { & $vswhere -products * -property installationPath | Select-Object -First 1 }
if (-not (Test-Path "$vcRoot\MSBuild\Microsoft\VC\v160\Platforms\x64\PlatformToolsets\v142")) {
  throw "VS 2019 (v142) build tools are missing after the install; add 'MSVC v142' in the Visual Studio Installer."
}

Write-Host "   7-Zip (LLVM install step unpacks with 7z)"
if (-not (Test-Path "C:\Program Files\7-Zip\7z.exe")) {
  $msi = Get-File "https://www.7-zip.org/a/7z2408-x64.msi" "7z-x64.msi"
  Start-Process msiexec -Wait -ArgumentList "/i `"$msi`" /qn"
}
Add-MachinePath "C:\Program Files\7-Zip"

Write-Host "   jq (the Flutter install step reads release JSON with jq)"
New-Item -ItemType Directory -Force -Path "C:\tools\bin" | Out-Null
if (-not (Test-Path "C:\tools\bin\jq.exe")) {
  Invoke-WebRequest -UseBasicParsing "https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-windows-amd64.exe" -OutFile "C:\tools\bin\jq.exe"
}
Add-MachinePath "C:\tools\bin"

Write-Host "== 6/9 .NET 8 SDK + NuGet (MSI build)"
if (-not (Test-Path "C:\Program Files\dotnet\dotnet.exe")) {
  $ps1 = Get-File "https://dot.net/v1/dotnet-install.ps1" "dotnet-install.ps1"
  & $ps1 -Channel 8.0 -InstallDir "C:\Program Files\dotnet"
}
Add-MachinePath "C:\Program Files\dotnet"
New-Item -ItemType Directory -Force -Path "C:\tools\nuget" | Out-Null
if (-not (Test-Path "C:\tools\nuget\nuget.exe")) {
  Invoke-WebRequest -UseBasicParsing "https://dist.nuget.org/win-x86-commandline/latest/nuget.exe" -OutFile "C:\tools\nuget\nuget.exe"
}
Add-MachinePath "C:\tools\nuget"

Write-Host "== 7/9 rustup (machine-wide; the workflow installs Rust 1.75 itself)"
[Environment]::SetEnvironmentVariable("RUSTUP_HOME", "C:\rust\rustup", "Machine"); $env:RUSTUP_HOME = "C:\rust\rustup"
[Environment]::SetEnvironmentVariable("CARGO_HOME", "C:\rust\cargo", "Machine"); $env:CARGO_HOME = "C:\rust\cargo"
if (-not (Test-Path "C:\rust\cargo\bin\rustup.exe")) {
  $exe = Get-File "https://static.rust-lang.org/rustup/dist/x86_64-pc-windows-msvc/rustup-init.exe" "rustup-init.exe"
  & $exe -y --no-modify-path --profile minimal --default-toolchain none
}
Add-MachinePath "C:\rust\cargo\bin"

Write-Host "== 8/9 folders + Defender exclusions (Defender scanning slows builds 2-3x)"
foreach ($d in "C:\hostedtoolcache\windows", "C:\vcpkg", $RunnerDir) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
try { Add-MpPreference -ExclusionPath $RunnerDir, "C:\hostedtoolcache", "C:\vcpkg", "C:\rust" } catch { Write-Host "  (Defender not present, skipped)" }

Write-Host "== 9/9 GitHub Actions runner as a service"
if (-not (Test-Path "$RunnerDir\config.cmd")) {
  $a = Get-LatestAsset "actions/runner" '^actions-runner-win-x64-[\d.]+\.zip$'
  $zip = Get-File $a.browser_download_url $a.name
  Expand-Archive $zip -DestinationPath $RunnerDir -Force
}
# Same tool-cache path as GitHub's image; RustDesk's workflow hard-codes
# C:/hostedtoolcache/windows/flutter/... when it swaps in its patched engine.
@(
  "RUNNER_TOOL_CACHE=C:\hostedtoolcache\windows",
  "AGENT_TOOLSDIRECTORY=C:\hostedtoolcache\windows",
  "RUSTUP_HOME=C:\rust\rustup",
  "CARGO_HOME=C:\rust\cargo"
) | Set-Content -Encoding ascii "$RunnerDir\.env"
Push-Location $RunnerDir
if (-not (Test-Path "$RunnerDir\.runner")) {
  # Register first, then create the service ourselves: config.cmd --runasservice
  # throws PlatformNotSupportedException on some Windows builds.
  & .\config.cmd --unattended --replace --url $RepoUrl --token $Token `
    --name "$env:COMPUTERNAME-sb-win" --labels $Label --work _work
  if ($LASTEXITCODE -ne 0) { throw "runner registration failed" }
}
$owner, $repo = ($RepoUrl.TrimEnd('/') -split '/')[-2, -1]
$svcName = "actions.runner.$owner-$repo.$env:COMPUTERNAME-sb-win"
if (-not (Get-Service $svcName -ErrorAction SilentlyContinue)) {
  New-Service -Name $svcName -DisplayName "GitHub Actions Runner ($owner-$repo.$env:COMPUTERNAME-sb-win)" `
    -BinaryPathName "`"$RunnerDir\bin\RunnerService.exe`"" -StartupType Automatic | Out-Null
  sc.exe config $svcName start= delayed-auto | Out-Null
  sc.exe failure $svcName reset= 86400 actions= restart/60000/restart/60000/restart/60000 | Out-Null
}
Start-Service $svcName
Pop-Location

Write-Host ""
Write-Host "Done. The runner should show as Idle under fork -> Settings -> Actions -> Runners"
Write-Host "with labels: self-hosted, Windows, X64, $Label"
Write-Host "REBOOT this VM once now, so the runner service picks up the new PATH and the" -ForegroundColor Yellow
Write-Host "Visual Studio install completes. The runner service starts by itself afterwards." -ForegroundColor Yellow
