# VM1 (Windows) : journal de la gateway Kong EN DIRECT, lisible : chaque requete sur une ligne avec l'heure, le chemin
# appele, le role, le code de reponse, la duree et l'adresse a laquelle Kong l'a transmise (ou la raison du refus).
# Memes options que logs-kong.sh (ecrites avec deux tirets) :
#   logs-kong.ps1                          # les 20 dernieres requetes, puis en direct
#   logs-kong.ps1 --detail                 # un bloc par requete
#   logs-kong.ps1 --erreurs                # seulement les reponses >= 400 (401, 403, 429, 502...)
#   logs-kong.ps1 --role=accueil           # un seul role
#   logs-kong.ps1 --chemin=/api/stocks     # seulement les chemins contenant ce texte
#   logs-kong.ps1 --lignes=100             # historique plus long (--lignes=0 : seulement le direct)
#   logs-kong.ps1 --sans-suivi             # affiche les dernieres requetes puis s'arrete (utilise par le panneau)
#   logs-kong.ps1 --brut                   # lignes JSON telles quelles
#   logs-kong.ps1 --erreurs-kong           # ajoute (avant) les erreurs internes recentes de Kong
# Ctrl+C affiche un bilan. Source : /tmp/kong-requests.log du conteneur (plugin file-log). La cle d'API n'est jamais affichee.
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
Update-PathSession
$conteneur = 'medilink-kong'
$lignes = 20
$sansSuivi = $false
$erreursKong = $false
$pourFormat = @()
foreach ($a in $args) {
    if ($a -match '^--lignes=(\d+)$') { $lignes = [int]$Matches[1] }
    elseif ($a -eq '--sans-suivi') { $sansSuivi = $true }
    elseif ($a -eq '--erreurs-kong') { $erreursKong = $true }
    else { $pourFormat += [string]$a }
}

if (-not (Test-DockerPret) -or -not (@(& docker ps --format '{{.Names}}') -contains $conteneur)) {
    Write-Host "Le conteneur $conteneur ne tourne pas. Le demarrer : deploy\vm1\windows\start-gateway.ps1"
    exit 1
}

if ($erreursKong) {
    & docker logs --tail 300 $conteneur 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '\[(error|crit|alert|emerg)\]' } | ForEach-Object { "ERREUR KONG  $_" }
}

[Console]::OutputEncoding = [Text.Encoding]::UTF8
$OutputEncoding = New-Object Text.UTF8Encoding $false
& docker exec $conteneur touch /tmp/kong-requests.log
$suivi = if ($sansSuivi) { @() } else { @('-F') }
& docker exec $conteneur tail -n $lignes @suivi /tmp/kong-requests.log | & node (Join-Path $racine 'deploy\vm1\lib\kong-log.js') @pourFormat
