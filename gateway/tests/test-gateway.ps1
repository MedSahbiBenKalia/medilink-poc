# MediLink - tache 10 : verification de la gateway Kong
#
#   .\tests\test-gateway.ps1                                   # plan B (Kong sur localhost)
#   .\tests\test-gateway.ps1 -Gateway http://192.168.1.14:8000 # depuis n'importe quel PC le jour J
#   .\tests\test-gateway.ps1 -Faux                             # avec tests\faux-upstreams.js : verifie aussi les chemins
#
# Verifie : 401 sans cle / cle inconnue, 403 pour un role non autorise, passage pour un role autorise,
# 429 en rafale. Les cles sont lues dans gateway\.env (sinon .env.example).
# Compatible Windows PowerShell 5.1 et PowerShell 7.
param(
    [string]$Gateway = 'http://localhost:8000',
    [switch]$Faux
)

$ErrorActionPreference = 'Stop'
$Gateway = $Gateway.TrimEnd('/')

# --- Cles d'API depuis le fichier .env de la gateway ---
$envFile = Join-Path $PSScriptRoot '..\.env'
if (-not (Test-Path $envFile)) { $envFile = Join-Path $PSScriptRoot '..\.env.example' }
$conf = @{}
Get-Content $envFile | Where-Object { $_ -match '^\s*([A-Z_0-9]+)=(.*)$' } | ForEach-Object {
    $conf[$Matches[1]] = $Matches[2].Trim()
}
$cles = [ordered]@{
    accueil     = $conf['CLE_ACCUEIL']
    soins       = $conf['CLE_SOINS']
    facturation = $conf['CLE_FACTURATION']
    pharmacie   = $conf['CLE_PHARMACIE']
    admin       = $conf['CLE_ADMIN']
}

function Invoke-Gateway {
    param([string]$Path, [string]$Cle)
    $headers = @{}
    if ($Cle) { $headers['apikey'] = $Cle }
    try {
        $r = Invoke-WebRequest -Uri "$Gateway$Path" -Headers $headers -UseBasicParsing -TimeoutSec 20
        return @{ Status = [int]$r.StatusCode; Body = $r.Content }
    } catch {
        $resp = $_.Exception.Response
        if ($null -eq $resp) { throw "Gateway injoignable ($Gateway) : $($_.Exception.Message)" }
        $body = $null
        if ($_.ErrorDetails) { $body = $_.ErrorDetails.Message }
        return @{ Status = [int]$resp.StatusCode; Body = $body }
    }
}

$script:ok = 0; $script:ko = 0; $script:avert = 0
function Write-Resultat {
    param([bool]$Succes, [string]$Message, [switch]$Avertissement)
    if ($Avertissement) { $script:avert++; Write-Host "  AVERT  $Message" -ForegroundColor Yellow; return }
    if ($Succes) { $script:ok++; Write-Host "  OK     $Message" -ForegroundColor Green }
    else { $script:ko++; Write-Host "  KO     $Message" -ForegroundColor Red }
}

# --- Routes : chemin appele, chemin attendu cote brique, roles autorises (kong.template.yml) ---
$routes = @(
    @{ Path = '/api/patients/IPG-0001';      Amont = '/patients/IPG-0001';      Roles = 'accueil','soins','admin' }
    @{ Path = '/api/couvertures/IPG-0001';   Amont = '/couvertures/IPG-0001';   Roles = 'accueil','admin' }
    @{ Path = '/api/sejours/SEJ-0001/actes'; Amont = '/sejours/SEJ-0001/actes'; Roles = 'accueil','soins','admin' }
    @{ Path = '/api/lits/libres';            Amont = '/lits/libres';            Roles = 'accueil','soins','admin' }
    @{ Path = '/api/stocks/PARA500';         Amont = '/stocks/PARA500';         Roles = 'soins','pharmacie','admin' }
    @{ Path = '/api/factures/FAC-0001';      Amont = '/factures/FAC-0001';      Roles = 'facturation','admin' }
    @{ Path = '/api/commandes/CMD-0001';     Amont = '/commandes/CMD-0001';     Roles = 'pharmacie','facturation','admin' }
    @{ Path = '/api/workflow/engine';        Amont = '/engine-rest/engine';     Roles = 'accueil','soins','facturation','pharmacie','admin' }
    @{ Path = '/api/esb-soins/health';       Amont = '/esb-soins/health';       Roles = 'soins','admin' }
    @{ Path = '/api/esb-gestion/health';     Amont = '/esb-gestion/health';     Roles = 'facturation','pharmacie','admin' }
)

Write-Host "Gateway : $Gateway   (cles : $(Split-Path $envFile -Leaf))"

Write-Host "`n1. Refus sans cle (attendu 401)"
$r = Invoke-Gateway -Path '/api/patients/IPG-0001'
Write-Resultat ($r.Status -eq 401) "sans cle -> $($r.Status) $($r.Body)"
$r = Invoke-Gateway -Path '/api/patients/IPG-0001' -Cle 'cle-pirate'
Write-Resultat ($r.Status -eq 401) "cle inconnue -> $($r.Status) $($r.Body)"

Write-Host "`n2. Droits par role (attendu : 403 si le role n'est pas autorise)"
foreach ($route in $routes) {
    foreach ($role in $cles.Keys) {
        Start-Sleep -Milliseconds 250   # reste sous la limite de debit (5 req/s par role)
        $r = Invoke-Gateway -Path $route.Path -Cle $cles[$role]
        $autorise = $route.Roles -contains $role
        $libelle = "{0,-12} {1,-30} -> {2}" -f $role, $route.Path, $r.Status
        if (-not $autorise) {
            Write-Resultat ($r.Status -eq 403) "$libelle (refus attendu)"
        } elseif ($r.Status -in 401, 403, 429) {
            Write-Resultat $false "$libelle (passage attendu)"
        } elseif ($r.Status -in 502, 503, 504) {
            Write-Resultat $true "$libelle (passage OK, mais brique eteinte ou injoignable)" -Avertissement
        } elseif ($Faux) {
            $echo = $r.Body | ConvertFrom-Json
            $cheminOk = $echo.chemin -eq $route.Amont
            $cleMasquee = $null -eq $echo.apikeyRecue
            Write-Resultat ($cheminOk -and $cleMasquee) "$libelle amont=$($echo.chemin) consommateur=$($echo.consommateur) cleTransmise=$(-not $cleMasquee)"
        } else {
            Write-Resultat $true "$libelle (la brique a repondu)"
        }
    }
}

Write-Host "`n3. Limite de debit (rafale de 10 requetes en moins d'une seconde, attendu au moins un 429)"
Start-Sleep -Seconds 1
$codes = 1..10 | ForEach-Object { (Invoke-Gateway -Path '/api/workflow/engine' -Cle $cles['admin']).Status }
$nb429 = @($codes | Where-Object { $_ -eq 429 }).Count
Write-Resultat ($nb429 -gt 0) "codes : $($codes -join ' ')  ($nb429 x 429)"

Write-Host "`nBilan : $script:ok OK, $script:ko KO, $script:avert avertissement(s)"
if ($script:ko -gt 0) { exit 1 }
