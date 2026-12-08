# VM3 (Azure, Windows Server) : demarre les partenaires (faux CNAM SOAP 8101 ; Assureur 8102, Portail CNAM 8103,
# Fournisseur 8104 via Mockoon). Passe par l'agent du panneau (meme commande que le bouton du panneau du PC) :
# l'agent est demarre s'il ne tourne pas.
#
# Usage (PowerShell, depuis le depot, apres un git pull) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm3\start-partners.ps1
#
# Relancable : un partenaire deja demarre est laisse tel quel (le panneau le detecte). Attend jusqu'a 4 minutes
# que les 4 ports repondent (le 1er lancement de SoapUI et de Mockoon est lent).
param(
    [string]$Machine = 'vm3',
    [int]$Port = 7070,
    [int]$AttenteS = 240
)

$ErrorActionPreference = 'Stop'
$base = "http://localhost:$Port/api/m/$Machine"
$partenaires = @(@('cnam', 8101, 'CNAM SOAP'), @('mockoon', 8102, 'Assureur'), @('mockoon', 8103, 'Portail CNAM'), @('mockoon', 8104, 'Fournisseur'))

function Test-Port([int]$p) { return [bool](Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue) }

if (-not (Test-Port $Port)) {
    Write-Host 'Agent du panneau absent : demarrage...'
    & (Join-Path $PSScriptRoot 'start-agent.ps1') -Machine $Machine -Port $Port
    if ($LASTEXITCODE -ne 0) { exit 1 }
}

foreach ($id in 'cnam', 'mockoon') {
    $ports = ($partenaires | Where-Object { $_[0] -eq $id } | ForEach-Object { $_[1] })
    if (($ports | Where-Object { -not (Test-Port $_) }).Count -eq 0) { Write-Host "$id : deja en marche."; continue }
    $r = Invoke-RestMethod -Method Post -Uri "$base/brique/$id/demarrer" -TimeoutSec 15
    Write-Host "$id : demarrage lance (tache $($r.job))."
}

$debut = Get-Date
do {
    Start-Sleep -Seconds 3
    $attente = @($partenaires | Where-Object { -not (Test-Port $_[1]) })
    $ecoule = [int]((Get-Date) - $debut).TotalSeconds
    if ($attente.Count -gt 0) { Write-Host ("  {0,3} s : en attente de {1}" -f $ecoule, (($attente | ForEach-Object { "$($_[2]) ($($_[1]))" }) -join ', ')) }
} while ($attente.Count -gt 0 -and $ecoule -lt $AttenteS)

Write-Host ''
& (Join-Path $PSScriptRoot 'status.ps1')
if ($attente.Count -gt 0) { Write-Host "ATTENTION : tous les ports ne repondent pas apres $AttenteS s (voir panel\logs\cnam.log et panel\logs\mockoon.log)." -ForegroundColor Red; exit 1 }
