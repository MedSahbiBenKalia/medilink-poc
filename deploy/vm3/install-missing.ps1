# VM3 (Azure, Windows Server) : installe ce qui manque pour les partenaires (CNAM SOAP + Mockoon) et l'agent du panneau.
# Relancable : ce qui est deja installe est saute. A lancer dans PowerShell EN ADMINISTRATEUR.
#
# Usage :
#   powershell -ExecutionPolicy Bypass -File install-missing.ps1
#   powershell -ExecutionPolicy Bypass -File install-missing.ps1 -Jeton "<jeton du PC>"
#
# Premier lancement sur une VM vide (le depot n'est pas encore la) : telecharger ce seul fichier, puis le lancer :
#   curl.exe -L -o install-missing.ps1 https://raw.githubusercontent.com/MedSahbiBenKalia/medilink-poc/deploy/multi-machine/deploy/vm3/install-missing.ps1
#
# Ce que le script fait, dans l'ordre : Git, Node.js 22, Tailscale, SoapUI 5.10.1 (avec son JRE), Mockoon CLI, clone du depot,
# jeton du panneau, regle du pare-feu Windows (8101-8104 et 7070, depuis Tailscale seulement), puis check-install.ps1.
# Il ne connecte PAS Tailscale (tailscale up demande une connexion dans un navigateur).
param(
    [string]$Depot = (Join-Path $HOME 'medilink-poc'),
    [string]$Branche = 'deploy/multi-machine',
    [string]$UrlDepot = 'https://github.com/MedSahbiBenKalia/medilink-poc.git',
    [string]$Jeton = '',
    [string]$SoapuiVersion = '5.10.1',
    [int]$NodeMajeur = 22,
    [string]$RegleParefeu = 'MediLink VM3 (Tailscale)'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$estAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $estAdmin) { throw 'Lancer PowerShell en administrateur (clic droit > Executer en tant qu administrateur).' }

$dossierSoapui = "C:\Program Files\SmartBear\SoapUI-$SoapuiVersion"
$temp = Join-Path $env:TEMP 'medilink-install'
New-Item -ItemType Directory -Force $temp | Out-Null

function Update-PathSession {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Test-Commande([string]$nom) { return [bool](Get-Command $nom -ErrorAction SilentlyContinue) }

function Get-Fichier([string]$url, [string]$sortie) {
    Write-Host "  telechargement : $url"
    & curl.exe -L --fail --silent --show-error -o $sortie $url
    if ($LASTEXITCODE -ne 0) { throw "Echec du telechargement : $url" }
}

function Add-PathMachine([string]$dossier) {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if (($machine -split ';') -notcontains $dossier) {
        [Environment]::SetEnvironmentVariable('Path', "$machine;$dossier", 'Machine')
    }
    Update-PathSession
}

function Write-Titre([string]$t) { Write-Host ''; Write-Host "=== $t" -ForegroundColor Cyan }

Update-PathSession

# ---------------------------------------------------------------- Git
Write-Titre 'Git'
if (Test-Commande 'git') {
    Write-Host '  deja installe.'
} else {
    $release = Invoke-RestMethod 'https://api.github.com/repos/git-for-windows/git/releases/latest' -Headers @{ 'User-Agent' = 'medilink-install' }
    $asset = $release.assets | Where-Object { $_.name -match '^Git-.*-64-bit\.exe$' } | Select-Object -First 1
    if (-not $asset) { throw 'Installeur Git 64 bits introuvable dans la derniere release.' }
    $f = Join-Path $temp $asset.name
    Get-Fichier $asset.browser_download_url $f
    Start-Process $f -ArgumentList '/VERYSILENT', '/NORESTART', '/SP-' -Wait
    Update-PathSession
    if (-not (Test-Commande 'git')) { Add-PathMachine 'C:\Program Files\Git\cmd' }
    Write-Host "  installe : $(git --version)"
}

# ---------------------------------------------------------------- Node.js
Write-Titre "Node.js $NodeMajeur"
$nodeOk = $false
if (Test-Commande 'node') {
    $v = [int]((node -v).TrimStart('v').Split('.')[0])
    if ($v -ge 18) { $nodeOk = $true; Write-Host "  deja installe : $(node -v)" }
}
if (-not $nodeOk) {
    $index = Invoke-RestMethod 'https://nodejs.org/dist/index.json'
    $version = ($index | Where-Object { $_.version -like "v$NodeMajeur.*" } | Select-Object -First 1).version
    if (-not $version) { throw "Version $NodeMajeur de Node.js introuvable sur nodejs.org." }
    $f = Join-Path $temp "node-$version-x64.msi"
    Get-Fichier "https://nodejs.org/dist/$version/node-$version-x64.msi" $f
    Start-Process msiexec.exe -ArgumentList '/i', "`"$f`"", '/qn', '/norestart' -Wait
    Update-PathSession
    if (-not (Test-Commande 'node')) { Add-PathMachine 'C:\Program Files\nodejs' }
    Write-Host "  installe : $(node -v)"
}

# ---------------------------------------------------------------- Tailscale
Write-Titre 'Tailscale'
$dirTs = 'C:\Program Files\Tailscale'
if (Test-Path (Join-Path $dirTs 'tailscale.exe')) {
    Write-Host '  deja installe.'
} else {
    $f = Join-Path $temp 'tailscale.msi'
    Get-Fichier 'https://pkgs.tailscale.com/stable/tailscale-setup-latest-amd64.msi' $f
    Start-Process msiexec.exe -ArgumentList '/i', "`"$f`"", '/quiet', '/norestart' -Wait
    Write-Host '  installe.'
}
Add-PathMachine $dirTs
$ip = (& (Join-Path $dirTs 'tailscale.exe') ip -4 2>$null | Select-Object -First 1)
if ($ip) { Write-Host "  connecte : $ip" } else { Write-Host '  NON connecte : lancer "tailscale up" puis ouvrir le lien affiche.' -ForegroundColor Yellow }

# ---------------------------------------------------------------- SoapUI
Write-Titre "SoapUI $SoapuiVersion (faux CNAM SOAP)"
if (Test-Path (Join-Path $dossierSoapui 'bin\mockservicerunner.bat')) {
    Write-Host "  deja installe : $dossierSoapui"
} else {
    $f = Join-Path $temp "SoapUI-x64-$SoapuiVersion.exe"
    Get-Fichier "https://dl.eviware.com/soapuios/$SoapuiVersion/SoapUI-x64-$SoapuiVersion.exe" $f
    # installeur install4j : -q = silencieux, -dir = dossier d'installation (JRE inclus)
    Start-Process $f -ArgumentList '-q', '-dir', "`"$dossierSoapui`"" -Wait
    if (-not (Test-Path (Join-Path $dossierSoapui 'bin\mockservicerunner.bat'))) { throw "SoapUI n'est pas installe dans $dossierSoapui (installer a la main et relancer)." }
    Write-Host "  installe : $dossierSoapui"
}

# ---------------------------------------------------------------- Mockoon CLI
Write-Titre 'Mockoon CLI 9 (assureur, portail CNAM, fournisseur)'
if (Test-Commande 'mockoon-cli') {
    Write-Host "  deja installe : $((cmd /c mockoon-cli --version 2>$null) | Select-Object -First 1)"
} else {
    cmd /c "npm install -g @mockoon/cli@9 2>&1" | Select-Object -Last 3
    Update-PathSession
    if (-not (Test-Commande 'mockoon-cli')) { Add-PathMachine (Join-Path $env:APPDATA 'npm') }
    Write-Host "  installe : $((cmd /c mockoon-cli --version 2>$null) | Select-Object -First 1)"
}

# ---------------------------------------------------------------- Depot
Write-Titre 'Depot MediLink'
if (Test-Path (Join-Path $Depot '.git')) {
    Write-Host "  deja clone : $Depot (faire git pull pour mettre a jour)"
} else {
    git clone -b $Branche $UrlDepot $Depot
    Write-Host "  clone dans $Depot (branche $Branche)"
}

# ---------------------------------------------------------------- Jeton du panneau
Write-Titre 'Jeton du panneau'
$fichierJeton = Join-Path $Depot 'panel\.token'
if ($Jeton) {
    Set-Content -Path $fichierJeton -Value $Jeton -Encoding ascii
    Write-Host '  panel\.token ecrit.'
} elseif ((Test-Path $fichierJeton) -and ((Get-Item $fichierJeton).Length -gt 0)) {
    Write-Host '  panel\.token deja present.'
} else {
    Write-Host '  ABSENT : relancer avec -Jeton "<jeton>" (le MEME que dans panel\.token sur le PC).' -ForegroundColor Yellow
}

# ---------------------------------------------------------------- Pare-feu
Write-Titre 'Pare-feu Windows'
if (Get-NetFirewallRule -DisplayName $RegleParefeu -ErrorAction SilentlyContinue) {
    Write-Host "  regle deja presente : $RegleParefeu"
} else {
    New-NetFirewallRule -DisplayName $RegleParefeu -Direction Inbound -Protocol TCP -LocalPort 8101-8104, 7070 -RemoteAddress '100.64.0.0/10' -Action Allow | Out-Null
    Write-Host "  regle creee : $RegleParefeu (TCP 8101-8104 et 7070, depuis 100.64.0.0/10 = Tailscale)"
}

# ---------------------------------------------------------------- Controle final
Write-Titre 'Controle'
$check = Join-Path $Depot 'deploy\vm3\check-install.ps1'
if (Test-Path $check) { & powershell -NoProfile -ExecutionPolicy Bypass -File $check } else { Write-Host '  check-install.ps1 introuvable (git pull ?)' -ForegroundColor Yellow }
