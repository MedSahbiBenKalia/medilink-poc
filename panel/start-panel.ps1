# Lance le panneau MediLink.
#   .\start-panel.ps1                          # 1 PC (config/local.json), ouvre le navigateur
#   .\start-panel.ps1 -Admin                   # idem, en administrateur (plus de fenetre UAC par action)
#   .\start-panel.ps1 -Config config/multi.json -Machine vm1    # une machine d'une config multi-PC
param(
    [string]$Config = 'config/local.json',
    [string]$Machine = '',
    [switch]$Admin,
    [switch]$SansNavigateur
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

$estAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($Admin -and -not $estAdmin) {
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', "`"$PSCommandPath`"", '-Config', $Config)
    if ($Machine) { $arguments += @('-Machine', $Machine) }
    if ($SansNavigateur) { $arguments += '-SansNavigateur' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments
    return
}

if (-not (Get-Command node -ErrorAction SilentlyContinue)) { throw 'Node.js est introuvable (installer Node 18 ou plus).' }

$cfg = Get-Content $Config -Raw | ConvertFrom-Json
$port = if ($cfg.panelPort) { $cfg.panelPort } else { 7070 }
$argsNode = @('server.js', '--config', $Config)
if ($Machine) { $argsNode += @('--machine', $Machine) }

if (-not $SansNavigateur) {
    Start-Job -ScriptBlock { param($p) Start-Sleep 2; Start-Process "http://localhost:$p" } -ArgumentList $port | Out-Null
}
$Host.UI.RawUI.WindowTitle = "Panneau MediLink ($port)"
node @argsNode
