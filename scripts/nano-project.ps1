# Windows PowerShell 5.1 or PowerShell 7 with Git for Windows.
param([string]$Minimig = '')
$ErrorActionPreference = 'Stop'
$gitExe = (Get-Command git.exe -CommandType Application).Source
$gitRoot = Split-Path (Split-Path $gitExe)
$bash = Join-Path $gitRoot 'bin\bash.exe'
if (!(Test-Path -LiteralPath $bash)) {
    throw 'Install Git for Windows with git.exe on PATH.'
}
$previousMini = $env:NANO_MINI
Push-Location (Split-Path $PSScriptRoot)
try {
    if ($Minimig) {
        $env:NANO_MINI = (Resolve-Path -LiteralPath $Minimig).Path
    } else {
        $env:NANO_MINI = ''
    }
    & $bash --noprofile --norc scripts/nano-project.sh
    if ($LASTEXITCODE -ne 0) { throw 'Project preparation failed.' }
} finally {
    $env:NANO_MINI = $previousMini
    Pop-Location
}
