# VM3 (Azure, Windows Server) : verifie ce qui est deja installe pour les partenaires (CNAM SOAP + Mockoon)
# et pour l'agent du panneau. Ne modifie rien. Code de sortie = nombre d'elements manquants.
#
# Usage (PowerShell, depuis n'importe ou) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm3\check-install.ps1
#   ... -SoapuiBin "D:\SoapUI\bin"        # SoapUI installe ailleurs
#   ... -IpAttendue 100.106.0.4           # adresse Tailscale attendue
#
# Pour installer ce qui manque : deploy\vm3\install-missing.ps1
param(
    [string]$SoapuiBin = 'C:\Program Files\SmartBear\SoapUI-5.10.1\bin',
    [string]$IpAttendue = '100.106.0.4',
    [string]$RegleParefeu = 'MediLink VM3 (Tailscale)',
    [int]$NodeMin = 18
)

$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:manque = 0

function Write-Etat([string]$nom, [bool]$ok, [string]$detail, [string]$aide = '') {
    if ($ok) {
        Write-Host ('  [OK]     {0,-22} {1}' -f $nom, $detail) -ForegroundColor Green
    } else {
        $script:manque++
        Write-Host ('  [MANQUE] {0,-22} {1}' -f $nom, $detail) -ForegroundColor Red
        if ($aide) { Write-Host ('           -> {0}' -f $aide) -ForegroundColor DarkGray }
    }
}

function Get-CheminCommande([string]$nom, [string[]]$autres = @()) {
    $c = Get-Command $nom -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    foreach ($a in $autres) { if (Test-Path $a) { return $a } }
    return $null
}

Write-Host "Machine : $env:COMPUTERNAME  ($((Get-CimInstance Win32_OperatingSystem).Caption))"
Write-Host "Depot   : $racine"
Write-Host ''
Write-Host '--- Logiciels'

# Tailscale
$ts = Get-CheminCommande 'tailscale' @('C:\Program Files\Tailscale\tailscale.exe')
if ($ts) {
    $ip = (& $ts ip -4 2>$null | Select-Object -First 1)
    if ($ip -and $ip -eq $IpAttendue) { Write-Etat 'Tailscale' $true "connecte, $ip" }
    elseif ($ip) { Write-Etat 'Tailscale' $true "connecte, $ip (attendu $IpAttendue : adapter pc-3vm.json si besoin)" }
    else { Write-Etat 'Tailscale' $false 'installe mais non connecte' 'tailscale up' }
} else {
    Write-Etat 'Tailscale' $false 'absent' 'install-missing.ps1'
}

# Git
$git = Get-CheminCommande 'git'
if ($git) { Write-Etat 'Git' $true ((& $git --version) -replace 'git version ', '') } else { Write-Etat 'Git' $false 'absent' 'install-missing.ps1' }

# Node.js et npm
$node = Get-CheminCommande 'node'
if ($node) {
    $v = (& $node -v).TrimStart('v')
    $majeur = [int]($v.Split('.')[0])
    Write-Etat 'Node.js' ($majeur -ge $NodeMin) "v$v (minimum $NodeMin, conseille 22)" 'install-missing.ps1'
} else {
    Write-Etat 'Node.js' $false 'absent' 'install-missing.ps1'
}
$npm = Get-CheminCommande 'npm'
if ($npm) { Write-Etat 'npm' $true ((& cmd /c npm -v 2>$null) | Select-Object -First 1) } else { Write-Etat 'npm' $false 'absent (vient avec Node.js)' 'install-missing.ps1' }

# SoapUI (faux CNAM SOAP) : le script mockservicerunner.bat et le JRE livre avec l'installeur
$runner = Join-Path $SoapuiBin 'mockservicerunner.bat'
if (Test-Path $runner) {
    $jre = Join-Path (Split-Path $SoapuiBin -Parent) 'jre\bin\java.exe'
    $java = Get-CheminCommande 'java'
    $detailJava = if (Test-Path $jre) { 'JRE livre avec SoapUI' } elseif ($java) { 'Java du systeme' } else { 'AUCUN Java' }
    Write-Etat 'SoapUI' ($detailJava -ne 'AUCUN Java') "$SoapuiBin ($detailJava)" 'reinstaller SoapUI avec install-missing.ps1'
} else {
    Write-Etat 'SoapUI' $false "mockservicerunner.bat introuvable dans $SoapuiBin" 'install-missing.ps1'
}

# Mockoon CLI (assureur, portail CNAM, fournisseur)
$mk = Get-CheminCommande 'mockoon-cli'
if ($mk) { Write-Etat 'Mockoon CLI' $true ((& cmd /c mockoon-cli --version 2>$null) | Select-Object -First 1) } else { Write-Etat 'Mockoon CLI' $false 'absent (sera telecharge au 1er lancement par npx, sinon : npm i -g @mockoon/cli@9)' 'install-missing.ps1' }

Write-Host ''
Write-Host '--- Depot et panneau'

if (Test-Path (Join-Path $racine '.git')) {
    $branche = if ($git) { (& $git -C $racine rev-parse --abbrev-ref HEAD) } else { '?' }
    Write-Etat 'Depot MediLink' $true "$racine (branche $branche)"
} else {
    Write-Etat 'Depot MediLink' $false 'pas un depot git' 'install-missing.ps1 (clone le depot)'
}
$fichierConfig = Join-Path $racine 'panel\config\pc-3vm.json'
$aVm3 = (Test-Path $fichierConfig) -and (Select-String -Path $fichierConfig -Pattern '"id": "vm3"' -Quiet)
Write-Etat 'Config machine vm3' $aVm3 'panel\config\pc-3vm.json' 'git pull origin deploy/multi-machine'
$jeton = Join-Path $racine 'panel\.token'
Write-Etat 'Jeton du panneau' ((Test-Path $jeton) -and ((Get-Item $jeton).Length -gt 0)) 'panel\.token (le MEME que sur le PC)' 'install-missing.ps1 -Jeton <jeton>'

Write-Host ''
Write-Host '--- Reseau'
$regle = Get-NetFirewallRule -DisplayName $RegleParefeu -ErrorAction SilentlyContinue
Write-Etat 'Pare-feu Windows' ($null -ne $regle) "regle '$RegleParefeu' (8101-8104, 7070 depuis Tailscale)" 'install-missing.ps1 (en administrateur)'

Write-Host ''
Write-Host '--- Etat des ports (information)'
foreach ($p in @(@('CNAM SOAP', 8101), @('Assureur', 8102), @('Portail CNAM', 8103), @('Fournisseur', 8104), @('Agent du panneau', 7070))) {
    $ecoute = Get-NetTCPConnection -LocalPort $p[1] -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    $etat = if ($ecoute) { "EN ECOUTE (pid $($ecoute.OwningProcess))" } else { 'ferme' }
    Write-Host ('  {0,-18} {1,-6} {2}' -f $p[0], $p[1], $etat)
}

Write-Host ''
if ($script:manque -eq 0) { Write-Host 'Tout est installe.' -ForegroundColor Green } else { Write-Host "$($script:manque) element(s) manquant(s) : lancer deploy\vm3\install-missing.ps1" -ForegroundColor Yellow }
exit $script:manque
