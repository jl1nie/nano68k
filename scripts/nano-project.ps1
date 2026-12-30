# Windows PowerShell 5.1 or PowerShell 7 with Git for Windows.
param(
    [string]$Minimig = '',
    [ValidateSet('ide','board','sweep')][string]$Build = 'ide',
    [string]$GwSh = 'gw_sh.exe'
)
$ErrorActionPreference = 'Stop'
$gitExe = (Get-Command git.exe -CommandType Application).Source
$gitRoot = Split-Path (Split-Path $gitExe)
$bash = Join-Path $gitRoot 'bin\bash.exe'
if (!(Test-Path -LiteralPath $bash)) {
    throw 'Install Git for Windows with git.exe on PATH.'
}
if ($Build -ne 'ide') {
    $tool = (Get-Command $GwSh -CommandType Application).Source
}
$previousTool = $env:GW_SH
$previousMini = $env:NANO_MINI
if ($Minimig) { $Minimig = (Resolve-Path -LiteralPath $Minimig).Path }
Push-Location (Split-Path $PSScriptRoot)
try {
    if ($Minimig) {
        $env:NANO_MINI = $Minimig
    } else {
        $env:NANO_MINI = ''
    }
    if ($Build -ne 'ide') { $env:GW_SH = $tool.Replace('\','/') }
    & $bash --noprofile --norc scripts/nano-project.sh ($Build.ToLowerInvariant())
    if ($LASTEXITCODE -ne 0) { throw 'Nano 20K command failed. Check the console and build logs.' }
} finally {
    $env:NANO_MINI = $previousMini
    $env:GW_SH = $previousTool
    Pop-Location
}
