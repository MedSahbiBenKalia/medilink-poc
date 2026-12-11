# Fonctions communes des scripts Windows de la VM1 et de la VM2 (deploy\vm1\windows, deploy\vm2\windows).
# Fichier ASCII uniquement (PowerShell 5.1).
#
# Deux usages :
#   1. "dot-sourcing" par les autres scripts :  . (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
#   2. commande directe (c'est ce que lance le panneau pour demarrer le moteur Docker) :
#        powershell -ExecutionPolicy Bypass -File deploy\lib\windows-commun.ps1 -ActionDocker Demarrer
#
# DOCKER SUR WINDOWS : deux modes, choisis automatiquement (ou force avec -Docker desktop|wsl dans install-missing.ps1)
#   desktop : Docker Desktop (Windows 10/11, un PC). Rien d'autre a faire.
#   wsl     : Windows Server (Docker Desktop n'y est pas pris en charge). Un moteur Docker tourne dans une distribution
#             WSL 2 (Ubuntu) nommee "medilink-docker". Une commande "docker.cmd" (dossier C:\ProgramData\MediLink\bin,
#             ajoute au PATH) relaie "docker ..." vers cette distribution : le panneau et les scripts n'y voient que du feu.
#             Les ports publies par Docker sont rendus joignables par l'adresse Tailscale avec "netsh interface portproxy".
#             Exige la virtualisation imbriquee : sur Azure, une taille Dlsv5, Dsv5, Dasv5, Fsv2... (PAS la serie B).
param([string]$ActionDocker = '')

$script:DistroWsl = 'medilink-docker'
$script:DossierMedilink = Join-Path $env:ProgramData 'MediLink'
$script:DossierShim = Join-Path $script:DossierMedilink 'bin'
$script:DossierWsl = Join-Path $script:DossierMedilink 'wsl'
$script:Temp = Join-Path $env:TEMP 'medilink-install'

# ---------------------------------------------------------------- utilitaires
function Write-Titre([string]$t) { Write-Host ''; Write-Host "=== $t" -ForegroundColor Cyan }

function Test-Admin {
    return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Update-PathSession {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Test-Commande([string]$nom) { return [bool](Get-Command $nom -ErrorAction SilentlyContinue) }

function Get-CheminCommande([string]$nom, [string[]]$autres = @()) {
    $c = Get-Command $nom -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    foreach ($a in $autres) { if (Test-Path $a) { return $a } }
    return $null
}

function Add-PathMachine([string]$dossier) {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if (($machine -split ';') -notcontains $dossier) {
        [Environment]::SetEnvironmentVariable('Path', "$machine;$dossier", 'Machine')
    }
    Update-PathSession
}

function Get-Fichier([string]$url, [string]$sortie) {
    New-Item -ItemType Directory -Force (Split-Path $sortie -Parent) | Out-Null
    Write-Host "  telechargement : $url"
    & curl.exe -L --fail --silent --show-error -o $sortie $url
    if ($LASTEXITCODE -ne 0) { throw "Echec du telechargement : $url" }
}

# Un port repond-il sur CETTE machine (127.0.0.1) ? Ne confond pas avec un "portproxy" qui ecoute sur l'adresse Tailscale.
function Test-PortLocal([int]$port, [int]$delaiMs = 700) {
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $r = $c.BeginConnect('127.0.0.1', $port, $null, $null)
        if ($r.AsyncWaitHandle.WaitOne($delaiMs) -and $c.Connected) { return $true }
        return $false
    } catch { return $false } finally { $c.Close() }
}

function Get-IpTailscale {
    $ErrorActionPreference = 'Continue'   # un programme natif qui ecrit sur stderr ne doit pas lever d'exception
    $ts = Get-CheminCommande 'tailscale' @('C:\Program Files\Tailscale\tailscale.exe')
    if (-not $ts) { return $null }
    return (& $ts ip -4 2>$null | Select-Object -First 1)
}

# Met ou ajoute CLE=valeur dans un fichier .env (meme comportement que setenv des scripts bash)
function Set-CleEnv([string]$fichier, [string]$cle, [string]$valeur) {
    $lignes = @()
    if (Test-Path $fichier) { $lignes = @(Get-Content $fichier) }
    $trouve = $false
    for ($i = 0; $i -lt $lignes.Count; $i++) {
        if ($lignes[$i] -match "^$([regex]::Escape($cle))=") { $lignes[$i] = "$cle=$valeur"; $trouve = $true }
    }
    if (-not $trouve) { $lignes += "$cle=$valeur" }
    [IO.File]::WriteAllLines($fichier, [string[]]$lignes, (New-Object Text.UTF8Encoding $false))
}

# ---------------------------------------------------------------- logiciels de base
function Install-Git {
    if (Test-Commande 'git') { Write-Host '  deja installe.'; return }
    $release = Invoke-RestMethod 'https://api.github.com/repos/git-for-windows/git/releases/latest' -Headers @{ 'User-Agent' = 'medilink-install' }
    $asset = $release.assets | Where-Object { $_.name -match '^Git-.*-64-bit\.exe$' } | Select-Object -First 1
    if (-not $asset) { throw 'Installeur Git 64 bits introuvable dans la derniere release.' }
    $f = Join-Path $script:Temp $asset.name
    Get-Fichier $asset.browser_download_url $f
    Start-Process $f -ArgumentList '/VERYSILENT', '/NORESTART', '/SP-' -Wait
    Update-PathSession
    if (-not (Test-Commande 'git')) { Add-PathMachine 'C:\Program Files\Git\cmd' }
    Write-Host "  installe : $(git --version)"
}

function Install-Node([int]$majeur = 22) {
    if (Test-Commande 'node') {
        $v = [int]((node -v).TrimStart('v').Split('.')[0])
        if ($v -ge 18) { Write-Host "  deja installe : $(node -v)"; return }
    }
    $index = Invoke-RestMethod 'https://nodejs.org/dist/index.json'
    $version = ($index | Where-Object { $_.version -like "v$majeur.*" } | Select-Object -First 1).version
    if (-not $version) { throw "Version $majeur de Node.js introuvable sur nodejs.org." }
    $f = Join-Path $script:Temp "node-$version-x64.msi"
    Get-Fichier "https://nodejs.org/dist/$version/node-$version-x64.msi" $f
    Start-Process msiexec.exe -ArgumentList '/i', "`"$f`"", '/qn', '/norestart' -Wait
    Update-PathSession
    if (-not (Test-Commande 'node')) { Add-PathMachine 'C:\Program Files\nodejs' }
    Write-Host "  installe : $(node -v)"
}

function Install-Tailscale {
    $dirTs = 'C:\Program Files\Tailscale'
    if (Test-Path (Join-Path $dirTs 'tailscale.exe')) {
        Write-Host '  deja installe.'
    } else {
        $f = Join-Path $script:Temp 'tailscale.msi'
        Get-Fichier 'https://pkgs.tailscale.com/stable/tailscale-setup-latest-amd64.msi' $f
        Start-Process msiexec.exe -ArgumentList '/i', "`"$f`"", '/quiet', '/norestart' -Wait
        Write-Host '  installe.'
    }
    Add-PathMachine $dirTs
    $ip = Get-IpTailscale
    if ($ip) { Write-Host "  connecte : $ip" } else { Write-Host '  NON connecte : lancer "tailscale up" puis ouvrir le lien affiche.' -ForegroundColor Yellow }
}

# ---------------------------------------------------------------- Docker : choix du mode
function Get-ModeDocker([string]$demande = 'auto') {
    if ($demande -eq 'desktop' -or $demande -eq 'wsl') { return $demande }
    if (Test-Path (Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe')) { return 'desktop' }
    if (Test-Path (Join-Path $script:DossierShim 'docker.cmd')) { return 'wsl' }
    # ProductType : 1 = poste de travail (Windows 10/11), 2 et 3 = Windows Server
    if ((Get-CimInstance Win32_OperatingSystem).ProductType -eq 1) { return 'desktop' }
    return 'wsl'
}

function Test-DockerPret {
    $ErrorActionPreference = 'Continue'   # un programme natif qui ecrit sur stderr ne doit pas lever d'exception
    if (-not (Test-Commande 'docker')) { return $false }
    & docker info --format '{{.ServerVersion}}' *> $null
    return ($LASTEXITCODE -eq 0)
}

# ---------------------------------------------------------------- Docker Desktop (poste Windows 10/11)
function Install-DockerDesktop {
    $ErrorActionPreference = 'Continue'   # un programme natif qui ecrit sur stderr ne doit pas lever d'exception
    $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
    if (Test-Path $exe) { Write-Host '  Docker Desktop deja installe.'; return $false }
    $f = Join-Path $script:Temp 'DockerDesktopInstaller.exe'
    Get-Fichier 'https://desktop.docker.com/win/main/amd64/Docker%20Desktop%20Installer.exe' $f
    Write-Host '  installation (quelques minutes)...'
    Start-Process $f -ArgumentList 'install', '--quiet', '--accept-license', '--backend=wsl-2' -Wait
    if (-not (Test-Path $exe)) { throw 'Docker Desktop ne s''est pas installe (lancer l''installeur a la main).' }
    # l'utilisateur courant doit etre dans le groupe docker-users pour piloter Docker Desktop
    & net localgroup docker-users $env:USERNAME /add 2>$null | Out-Null
    Write-Host '  installe. Se deconnecter / reconnecter (ou redemarrer), puis lancer Docker Desktop une fois et accepter les conditions.' -ForegroundColor Yellow
    return $true
}

function Start-DockerDesktop {
    if (Test-DockerPret) { return }
    $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
    if (-not (Test-Path $exe)) { throw 'Docker Desktop est introuvable (deploy\vmN\windows\install-missing.ps1).' }
    Write-Host '  Docker ne repond pas : lancement de Docker Desktop...'
    Start-Process $exe
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 3
        if (Test-DockerPret) { Write-Host "  Docker pret apres $(($i + 1) * 3) s"; return }
    }
    throw 'Docker Desktop ne repond toujours pas apres 3 minutes.'
}

# ---------------------------------------------------------------- Docker dans WSL 2 (Windows Server)
# Lance wsl.exe sans jamais lever d'exception : renvoie le code de sortie et le texte (UTF-8, sans caracteres nuls).
function Invoke-Wsl([string[]]$arguments) {
    $ancien = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $env:WSL_UTF8 = '1'
    try {
        $sortie = & wsl.exe @arguments 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $ancien }
    $texte = (($sortie -join "`n") -replace "`0", '')
    return [pscustomobject]@{ Code = $code; Texte = $texte }
}

function Test-DistroWsl {
    if (-not (Test-Commande 'wsl.exe')) { return $false }
    $r = Invoke-Wsl @('-l', '-q')
    if ($r.Code -ne 0) { return $false }
    return (($r.Texte -split "`n" | ForEach-Object { $_.Trim() }) -contains $script:DistroWsl)
}

# Active les fonctionnalites Windows necessaires a WSL 2. Renvoie $true si un redemarrage est necessaire.
function Enable-FonctionnalitesWsl {
    $redemarrer = $false
    foreach ($nom in 'Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform') {
        $f = Get-WindowsOptionalFeature -Online -FeatureName $nom -ErrorAction SilentlyContinue
        if ($f -and $f.State -eq 'Enabled') { Write-Host "  fonctionnalite $nom : deja activee."; continue }
        $r = Enable-WindowsOptionalFeature -Online -FeatureName $nom -NoRestart -All
        if ($r.RestartNeeded) { $redemarrer = $true }
        Write-Host "  fonctionnalite $nom : activee."
    }
    # Windows Server : WSL 2 a aussi besoin du role Hyper-V (sans lui : HCS_E_HYPERV_NOT_INSTALLED a l'import)
    if ((Get-CimInstance Win32_OperatingSystem).ProductType -ne 1 -and (Get-Command Install-WindowsFeature -ErrorAction SilentlyContinue)) {
        if ((Get-WindowsFeature -Name Hyper-V).Installed) {
            Write-Host '  role Hyper-V : deja installe.'
        } else {
            $r = Install-WindowsFeature -Name Hyper-V -IncludeManagementTools
            if ("$($r.RestartNeeded)" -eq 'Yes') { $redemarrer = $true }
            Write-Host '  role Hyper-V : installe.'
        }
    }
    return $redemarrer
}

# Noyau WSL 2 (telecharge depuis GitHub, sans Microsoft Store : absent de Windows Server)
function Install-NoyauWsl {
    $r = Invoke-Wsl @('--install', '--no-distribution')
    if ($r.Code -ne 0) {
        Write-Host '  "wsl --install --no-distribution" a echoue, essai de "wsl --update --web-download"'
        $r = Invoke-Wsl @('--update', '--web-download')
        if ($r.Code -ne 0) { Write-Host $r.Texte; throw 'Impossible d''installer le noyau WSL 2.' }
    }
    Invoke-Wsl @('--set-default-version', '2') | Out-Null
    $v = Invoke-Wsl @('--version')
    Write-Host ('  ' + (($v.Texte -split "`n" | Select-Object -First 1)))
}

function ConvertTo-CheminWsl([string]$chemin) {
    $c = (Resolve-Path $chemin).Path
    return ('/mnt/' + $c.Substring(0, 1).ToLower() + ($c.Substring(2) -replace '\\', '/'))
}

# Execute un script bash (texte) dans la distribution, en root, sortie affichee en direct
function Invoke-ScriptWsl([string]$contenu) {
    $f = Join-Path $script:Temp ('wsl-' + [guid]::NewGuid().ToString('N') + '.sh')
    New-Item -ItemType Directory -Force $script:Temp | Out-Null
    [IO.File]::WriteAllText($f, ($contenu -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding $false))
    $env:WSL_UTF8 = '1'
    & wsl.exe -d $script:DistroWsl -u root --exec bash (ConvertTo-CheminWsl $f)
    $code = $LASTEXITCODE
    Remove-Item $f -Force -ErrorAction SilentlyContinue
    return $code
}

function Get-UrlUbuntuWsl {
    # Image officielle Ubuntu 24.04 pour WSL : on prend la derniere version publiee
    $base = 'https://releases.ubuntu.com/noble/'
    $html = (Invoke-WebRequest $base -UseBasicParsing).Content
    $n = [regex]::Matches($html, 'ubuntu-24\.04\.(\d+)-wsl-amd64\.wsl') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Descending | Select-Object -First 1
    if ($null -eq $n) { throw "Image Ubuntu WSL introuvable sur $base" }
    return "${base}ubuntu-24.04.$n-wsl-amd64.wsl"
}

# Cree la distribution "medilink-docker" (Ubuntu importee, utilisateur root, sans question) et y installe Docker Engine.
function Install-DistroDocker {
    if (-not (Test-DistroWsl)) {
        $url = Get-UrlUbuntuWsl
        $f = Join-Path $script:Temp (Split-Path $url -Leaf)
        if (-not (Test-Path $f)) { Get-Fichier $url $f }
        $dir = Join-Path $script:DossierWsl $script:DistroWsl
        New-Item -ItemType Directory -Force $dir | Out-Null
        Write-Host "  import de la distribution $($script:DistroWsl) dans $dir"
        $r = Invoke-Wsl @('--import', $script:DistroWsl, $dir, $f, '--version', '2')
        if ($r.Code -ne 0) { Write-Host $r.Texte; throw 'wsl --import a echoue.' }
    } else {
        Write-Host "  distribution $($script:DistroWsl) deja presente."
    }
    $t = Invoke-Wsl @('-d', $script:DistroWsl, '-u', 'root', '--exec', 'true')
    if ($t.Code -ne 0) {
        Write-Host $t.Texte
        throw 'La distribution WSL 2 ne demarre pas. Sur Azure : la taille de la VM doit accepter la virtualisation imbriquee (Dlsv5, Dsv5, Dasv5, Fsv2... pas la serie B) et le type de securite doit etre Standard, pas Trusted Launch.'
    }
    $docker = Invoke-Wsl @('-d', $script:DistroWsl, '-u', 'root', '--exec', 'sh', '-c', 'command -v docker')
    if ($docker.Code -eq 0 -and $docker.Texte.Trim()) {
        Write-Host '  Docker Engine deja installe dans la distribution.'
    } else {
        Write-Host '  installation de Docker Engine dans la distribution (script officiel get.docker.com ; il attend 20 s, c''est normal)...'
        $code = Invoke-ScriptWsl @'
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates
curl -fsSL https://get.docker.com | sh
'@
        if ($code -ne 0) { throw 'L''installation de Docker Engine a echoue dans la distribution.' }
    }
    # systemd dans la distribution : le service docker demarre tout seul avec elle
    $code = Invoke-ScriptWsl @'
printf '[boot]\nsystemd=true\n' > /etc/wsl.conf
systemctl enable docker >/dev/null 2>&1 || true
'@
    Invoke-Wsl @('--terminate', $script:DistroWsl) | Out-Null
}

# Commande "docker" de Windows : relaie vers le moteur de la distribution (le dossier courant est conserve).
function Install-ShimDocker {
    New-Item -ItemType Directory -Force $script:DossierShim | Out-Null
    $contenu = "@echo off`r`nwsl.exe -d $($script:DistroWsl) -u root --cd `"%CD%`" --exec docker %*`r`nexit /b %ERRORLEVEL%`r`n"
    [IO.File]::WriteAllText((Join-Path $script:DossierShim 'docker.cmd'), $contenu, [Text.Encoding]::ASCII)
    Add-PathMachine $script:DossierShim
    Write-Host "  commande docker.cmd : $($script:DossierShim) (ajoute au PATH ; relancer les terminaux et l'agent du panneau)"
}

# Processus qui empeche la distribution de s'arreter (WSL arrete la machine virtuelle quand plus rien ne tourne).
# Cree par WMI : il survit a l'agent du panneau qui l'a lance (un enfant direct disparaitrait avec lui).
function Get-MaintienWsl {
    return @(Get-CimInstance Win32_Process -Filter "Name = 'wsl.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match 'sleep infinity' -and $_.CommandLine -match [regex]::Escape($script:DistroWsl) })
}

function Start-MaintienWsl {
    if ((Get-MaintienWsl).Count -gt 0) { Write-Host '  maintien de la distribution : deja actif.'; return }
    $cmd = "wsl.exe -d $($script:DistroWsl) -u root --exec /usr/bin/sleep infinity"
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd }
    if ($r.ReturnValue -ne 0) {
        Start-Process wsl.exe -ArgumentList '-d', $script:DistroWsl, '-u', 'root', '--exec', '/usr/bin/sleep', 'infinity' -WindowStyle Hidden
    }
    Start-Sleep -Seconds 2
    if ((Get-MaintienWsl).Count -gt 0) { Write-Host '  maintien de la distribution : lance (les conteneurs ne s''arretent plus tout seuls).' }
    else { Write-Host '  ATTENTION : le processus de maintien ne tourne pas : Windows arretera la distribution (et les conteneurs) apres quelques minutes d''inactivite.' -ForegroundColor Yellow }
}

# Demarre la distribution et le moteur Docker, attend qu'il reponde.
function Start-DockerWsl([int]$attenteS = 120) {
    if (-not (Test-DistroWsl)) { throw "La distribution WSL $($script:DistroWsl) n'existe pas : lancer deploy\vmN\windows\install-missing.ps1 (en administrateur)." }
    Start-MaintienWsl
    $debut = Get-Date
    $essai = 0
    while (((Get-Date) - $debut).TotalSeconds -lt $attenteS) {
        $r = Invoke-Wsl @('-d', $script:DistroWsl, '-u', 'root', '--exec', 'docker', 'info', '--format', '{{.ServerVersion}}')
        if ($r.Code -eq 0) { Write-Host "  Docker pret (moteur $($r.Texte.Trim()), distribution $($script:DistroWsl))"; return }
        $essai++
        if ($essai -eq 2) { Invoke-Wsl @('-d', $script:DistroWsl, '-u', 'root', '--exec', 'systemctl', 'start', 'docker') | Out-Null }
        if ($essai -eq 4) { Invoke-Wsl @('-d', $script:DistroWsl, '-u', 'root', '--exec', 'service', 'docker', 'start') | Out-Null }
        Start-Sleep -Seconds 3
    }
    throw "Le moteur Docker ne repond pas apres $attenteS s (voir : wsl -d $($script:DistroWsl) -u root -- journalctl -u docker -n 30)."
}

# Rend les ports publies par Docker (dans WSL) joignables par l'adresse Tailscale : ecoute sur <ip tailscale>:port
# et relaie vers 127.0.0.1:port (Windows y relaie lui-meme les ports de WSL). Persistant apres redemarrage. Administrateur.
function Update-PortProxy([int[]]$ports, [string]$ip = '') {
    $ErrorActionPreference = 'Continue'   # un programme natif qui ecrit sur stderr ne doit pas lever d'exception
    if (-not $ip) { $ip = Get-IpTailscale }
    if (-not $ip) { Write-Host '  ATTENTION : adresse Tailscale inconnue (tailscale up), redirections non creees.' -ForegroundColor Yellow; return }
    Set-Service -Name iphlpsvc -StartupType Automatic -ErrorAction SilentlyContinue
    Start-Service -Name iphlpsvc -ErrorAction SilentlyContinue
    foreach ($p in $ports) {
        & netsh interface portproxy delete v4tov4 listenaddress=$ip listenport=$p 2>$null | Out-Null
        & netsh interface portproxy add v4tov4 listenaddress=$ip listenport=$p connectaddress=127.0.0.1 connectport=$p | Out-Null
    }
    Write-Host "  redirections ${ip}:<port> vers 127.0.0.1:<port> creees pour : $($ports -join ', ')"
}

function Get-PortProxyPresents([int[]]$ports, [string]$ip) {
    $texte = (& netsh interface portproxy show v4tov4) -join "`n"
    return @($ports | Where-Object { $texte -match "$([regex]::Escape($ip))\s+$_\s" })
}

# Regle du pare-feu Windows : ports ouverts aux seules adresses Tailscale (et, si demande, au reseau de WSL / Docker :
# necessaire quand Kong, dans Docker, appelle des services qui tournent sur la meme machine)
function Set-ReglePareFeu([string]$nom, [string]$ports, [string]$sources = '100.64.0.0/10') {
    if (Get-NetFirewallRule -DisplayName $nom -ErrorAction SilentlyContinue) {
        Get-NetFirewallRule -DisplayName $nom | Remove-NetFirewallRule
        Write-Host "  regle $nom : remplacee"
    }
    New-NetFirewallRule -DisplayName $nom -Direction Inbound -Protocol TCP -LocalPort ($ports -split ',') -RemoteAddress ($sources -split ',') -Action Allow -Profile Any | Out-Null
    Write-Host "  regle creee : $nom (TCP $ports, depuis $sources)"
}

# ---------------------------------------------------------------- point d'entree "commande directe"
# Demarrer : met Docker en marche quel que soit le mode (utilise par le panneau quand Docker ne repond pas)
function Start-Docker([string]$mode = 'auto') {
    $m = Get-ModeDocker $mode
    if ($m -eq 'desktop') { Start-DockerDesktop } else { Start-DockerWsl }
}

if ($ActionDocker -eq 'Demarrer') {
    $ErrorActionPreference = 'Stop'
    Start-Docker
    exit 0
}
