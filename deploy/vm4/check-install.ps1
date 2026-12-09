# VM4 (Azure, Windows Server) : verifie ce qui est deja installe pour Camunda 7 et pour l'agent du panneau.
# Ne modifie rien. Code de sortie = nombre d'elements manquants.
#
# Usage (PowerShell, depuis n'importe ou) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm4\check-install.ps1
#   ... -DossierCamunda "D:\camunda"      # Camunda Run installe ailleurs
#   ... -IpAttendue 100.106.0.5           # adresse Tailscale attendue
#
# Pour installer ce qui manque : deploy\vm4\install-missing.ps1
param(
    [string]$DossierCamunda = 'C:\camunda',
    [string]$IpAttendue = '100.106.0.5',
    [string]$RegleParefeu = 'MediLink VM4 (Tailscale)',
    [int]$NodeMin = 18,
    [int]$JavaMin = 17
)

$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:manque = 0

function Write-Etat([string]$nom, [bool]$ok, [string]$detail, [string]$aide = '') {
    if ($ok) {
        Write-Host ('  [OK]     {0,-24} {1}' -f $nom, $detail) -ForegroundColor Green
    } else {
        $script:manque++
        Write-Host ('  [MANQUE] {0,-24} {1}' -f $nom, $detail) -ForegroundColor Red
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
    elseif ($ip) { Write-Etat 'Tailscale' $true "connecte, $ip (attendu $IpAttendue : adapter pc-4vm.json si besoin)" }
    else { Write-Etat 'Tailscale' $false 'installe mais non connecte' 'tailscale up' }
} else {
    Write-Etat 'Tailscale' $false 'absent' 'install-missing.ps1'
}

# Git
$git = Get-CheminCommande 'git'
if ($git) { Write-Etat 'Git' $true ((& $git --version) -replace 'git version ', '') } else { Write-Etat 'Git' $false 'absent' 'install-missing.ps1' }

# Node.js (agent du panneau)
$node = Get-CheminCommande 'node'
if ($node) {
    $v = (& $node -v).TrimStart('v')
    Write-Etat 'Node.js (agent)' ([int]($v.Split('.')[0]) -ge $NodeMin) "v$v (minimum $NodeMin, conseille 22)" 'install-missing.ps1'
} else {
    Write-Etat 'Node.js (agent)' $false 'absent' 'install-missing.ps1'
}

# Java 17 ou plus (Camunda 7.24)
$java = Get-CheminCommande 'java'
if ($java) {
    # "java -version" ecrit sur stderr : on le lit via cmd pour ne pas lever d'erreur PowerShell
    $sortie = (cmd /c "java -version 2>&1" | Select-Object -First 1)
    $majeur = 0
    if ($sortie -match '"(\d+)(?:\.(\d+))?') { $majeur = [int]$Matches[1]; if ($majeur -eq 1) { $majeur = [int]$Matches[2] } }
    Write-Etat 'Java (Camunda)' ($majeur -ge $JavaMin) "$sortie (minimum $JavaMin)" 'install-missing.ps1 (Temurin 17)'
} else {
    Write-Etat 'Java (Camunda)' $false 'absent' 'install-missing.ps1 (Temurin 17)'
}

# Camunda Run
$startBat = Join-Path $DossierCamunda 'start.bat'
if (Test-Path $startBat) {
    $jarVersion = (Get-ChildItem (Join-Path $DossierCamunda 'internal') -Recurse -Filter 'camunda-bpm-spring-boot-starter-webapp-core-*.jar' -ErrorAction SilentlyContinue | Select-Object -First 1)
    $detail = $DossierCamunda
    if ($jarVersion) { $detail += " ($($jarVersion.BaseName -replace 'camunda-bpm-spring-boot-starter-webapp-core-', 'version '))" }
    Write-Etat 'Camunda Run' $true $detail
} else {
    Write-Etat 'Camunda Run' $false "start.bat introuvable dans $DossierCamunda" 'install-missing.ps1'
}

# Connecteur HTTP de Camunda (userlib) : sans lui les taches automatiques du processus ne partent pas
$attendus = 'camunda-connect-core', 'camunda-connect-http-client', 'httpclient5', 'httpcore5', 'httpcore5-h2'
$userlib = Join-Path $DossierCamunda 'configuration\userlib'
$presents = @($attendus | Where-Object { Get-ChildItem $userlib -Filter "$_-*.jar" -ErrorAction SilentlyContinue })
Write-Etat 'Connecteur HTTP Camunda' ($presents.Count -eq $attendus.Count) "$($presents.Count)/$($attendus.Count) bibliotheques dans $userlib" 'install-missing.ps1 (utilise bpmn\setup-http-connector.ps1)'

Write-Host ''
Write-Host '--- Depot et panneau'

if (Test-Path (Join-Path $racine '.git')) {
    $branche = if ($git) { (& $git -C $racine rev-parse --abbrev-ref HEAD) } else { '?' }
    Write-Etat 'Depot MediLink' $true "$racine (branche $branche)"
} else {
    Write-Etat 'Depot MediLink' $false 'pas un depot git' 'install-missing.ps1 (clone le depot)'
}
$fichierConfig = Join-Path $racine 'panel\config\pc-4vm.json'
$aVm4 = (Test-Path $fichierConfig) -and (Select-String -Path $fichierConfig -Pattern '"id": "vm4"' -Quiet)
Write-Etat 'Config machine vm4' $aVm4 'panel\config\pc-4vm.json' 'git pull origin deploy/multi-machine'
$jeton = Join-Path $racine 'panel\.token'
Write-Etat 'Jeton du panneau' ((Test-Path $jeton) -and ((Get-Item $jeton).Length -gt 0)) 'panel\.token (le MEME que sur le PC)' 'install-missing.ps1 -Jeton <jeton>'

Write-Host ''
Write-Host '--- Reseau'
$regle = Get-NetFirewallRule -DisplayName $RegleParefeu -ErrorAction SilentlyContinue
Write-Etat 'Pare-feu Windows' ($null -ne $regle) "regle '$RegleParefeu' (8080, 7070 depuis Tailscale)" 'install-missing.ps1 (en administrateur)'

Write-Host ''
Write-Host '--- Etat des ports (information)'
foreach ($p in @(@('Camunda', 8080), @('Agent du panneau', 7070))) {
    $ecoute = Get-NetTCPConnection -LocalPort $p[1] -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    $etat = if ($ecoute) { "EN ECOUTE (pid $($ecoute.OwningProcess))" } else { 'ferme' }
    Write-Host ('  {0,-18} {1,-6} {2}' -f $p[0], $p[1], $etat)
}

Write-Host ''
if ($script:manque -eq 0) { Write-Host 'Tout est installe.' -ForegroundColor Green } else { Write-Host "$($script:manque) element(s) manquant(s) : lancer deploy\vm4\install-missing.ps1" -ForegroundColor Yellow }
exit $script:manque
