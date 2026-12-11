# Tests de Camunda 7 sur la VM4 (moteur, REST, Tasklist / Cockpit / Admin, processus deployes, comptes), a lancer depuis le PC.
#
#   .\deploy\tests\vm4\test-camunda.ps1                      # lecture seule
#   .\deploy\tests\vm4\test-camunda.ps1 -Ecriture            # + test du moteur : deploie un mini processus, le demarre, verifie qu'il se termine, le supprime
#   .\deploy\tests\vm4\test-camunda.ps1 -Hote localhost      # Camunda sur ce PC (etapes 1 a 3) au lieu de la VM4
#   .\deploy\tests\vm4\test-camunda.ps1 -SansAgent           # ne teste pas l'agent du panneau (port 7070)
#   .\deploy\tests\vm4\test-camunda.ps1 -SansKong            # ne teste pas le chemin Camunda via la gateway Kong (VM1)
#
# Verifie : port 8080 ; version du moteur ; webapps ; les 2 processus (BPMN) et leurs formulaires ; groupes et comptes de demo ;
# incidents ; chemin Camunda -> Kong (/api/workflow, en avertissement si Kong est arrete) ; agent du panneau (machine vm4).
# Le test -Ecriture n'utilise aucun autre service (ni ESB, ni services metier) et ne laisse rien derriere lui.
# Chaque ligne affiche [OK], [KO] ou [AVERT]. Code de sortie 1 s'il y a un KO.
param(
    [string]$Hote = '100.106.0.5',
    [string]$HoteKong = '100.106.0.2',
    [int]$PortAgent = 7070,
    [switch]$Ecriture,
    [switch]$SansAgent,
    [switch]$SansKong
)

$ErrorActionPreference = 'Stop'
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$moteur = "http://${Hote}:8080/engine-rest"
$script:ok = 0; $script:ko = 0; $script:avert = 0

function Resultat([string]$Nom, [bool]$Bon, [string]$Detail = '', [string]$Attendu = '') {
    $ligne = '{0} {1}  -> {2}' -f $(if ($Bon) { '[OK]   ' } else { '[KO]   ' }), $Nom, $Detail
    if ($Bon) { $script:ok++; Write-Host $ligne -ForegroundColor Green }
    else {
        $script:ko++; Write-Host $ligne -ForegroundColor Red
        if ($Attendu) { Write-Host "         $Attendu" -ForegroundColor Red }
    }
}
function Avertir([string]$Nom, [string]$Detail) { $script:avert++; Write-Host ('[AVERT] {0}  -> {1}' -f $Nom, $Detail) -ForegroundColor Yellow }
function Titre([string]$t) { Write-Host ''; Write-Host "===== $t" -ForegroundColor Cyan }

function Test-Port([string]$h, [int]$p, [int]$timeoutMs = 4000) {
    $c = New-Object Net.Sockets.TcpClient
    try {
        $r = $c.BeginConnect($h, $p, $null, $null)
        if (-not $r.AsyncWaitHandle.WaitOne($timeoutMs)) { return $false }
        $c.EndConnect($r); return $true
    } catch { return $false } finally { $c.Close() }
}

# Appel HTTP via curl.exe : renvoie Code, Texte, Json. -Fichier : envoi multipart d'un fichier (deploiement).
function Appeler([string]$Methode, [string]$Url, [string]$Corps = $null, [string[]]$Entetes = @(), [string[]]$Formulaire = @(), [switch]$Suivre) {
    $sortie = [IO.Path]::GetTempFileName()
    $a = @('-s', '-m', '30', '-o', $sortie, '-w', '%{http_code}', '-X', $Methode, $Url)
    if ($Suivre) { $a += '-L' }   # suit les redirections (les webapps renvoient 302 vers leur page de connexion)
    foreach ($e in $Entetes) { $a += @('-H', $e) }
    foreach ($f in $Formulaire) { $a += @('--form', $f) }
    $fichier = $null
    if ($Corps) {
        $fichier = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($fichier, $Corps, (New-Object Text.UTF8Encoding $false))
        $a += @('-H', 'Content-Type: application/json', '--data-binary', "@$fichier")
    }
    $code = & curl.exe @a
    $texte = [IO.File]::ReadAllText($sortie)
    Remove-Item $sortie -ErrorAction SilentlyContinue
    if ($fichier) { Remove-Item $fichier -ErrorAction SilentlyContinue }
    $json = $null
    try { $json = $texte | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Code = [int]$code; Texte = $texte; Json = $json }
}
function Court([string]$t) { $c = ($t -replace '\s+', ' '); if ($c.Length -gt 80) { return $c.Substring(0, 80) + '...' } return $c }

Write-Host "Camunda sur $Hote  (ecriture=$($Ecriture.IsPresent))"

# ------------------------------------------------------------------ 1. port et moteur
Titre '1. Port et moteur'
$o = Test-Port $Hote 8080
Resultat 'port 8080 Camunda' $o ($(if ($o) { 'ouvert' } else { 'ferme ou injoignable' })) 'sur la VM4 : powershell deploy\vm4\status.ps1 puis deploy\vm4\start-camunda.ps1'
if (-not $o) { Write-Host "`nCamunda ne repond pas sur $Hote. Verifier la VM4 (Azure), Tailscale, le pare-feu Windows, puis start-camunda.ps1." -ForegroundColor Red; exit 1 }
$v = Appeler 'GET' "$moteur/version"
Resultat 'version du moteur' ($v.Code -eq 200 -and $v.Json.version -match '^7\.') "HTTP $($v.Code) version $($v.Json.version)"
$e = Appeler 'GET' "$moteur/engine"
Resultat 'moteur "default"' ($e.Code -eq 200 -and (@($e.Json | Where-Object { $_.name -eq 'default' }).Count -eq 1)) "HTTP $($e.Code) $(Court $e.Texte)"

# ------------------------------------------------------------------ 2. webapps
Titre '2. Applications web (demarrage avec --webapps)'
foreach ($w in @(@('Tasklist', 'tasklist'), @('Cockpit', 'cockpit'), @('Admin', 'admin'))) {
    $r = Appeler 'GET' "http://${Hote}:8080/camunda/app/$($w[1])/" -Suivre
    Resultat "$($w[0]) (/camunda/app/$($w[1])/)" ($r.Code -eq 200) "HTTP $($r.Code)" 'Camunda doit etre lance avec --webapps (catalogue du panneau : camunda)'
}

# ------------------------------------------------------------------ 3. processus deployes
Titre '3. Processus deployes (deploy\vm4\deploy-processes.ps1)'
$defs = Appeler 'GET' "$moteur/process-definition?latestVersion=true"
$cles = @()
if ($defs.Json) { $cles = @($defs.Json | ForEach-Object { $_.key }) }
foreach ($k in 'processus1-admission-facturation', 'processus2-reapprovisionnement') {
    $d = @($defs.Json | Where-Object { $_.key -eq $k })
    Resultat "processus $k" ($d.Count -eq 1) $(if ($d.Count -eq 1) { "version $($d[0].version), id $($d[0].id)" } else { 'non deploye' }) 'sur la VM4 : powershell deploy\vm4\deploy-processes.ps1'
}
$dep = Appeler 'GET' "$moteur/deployment?sortBy=deploymentTime&sortOrder=desc"
if ($dep.Code -eq 200) {
    $noms = @($dep.Json | ForEach-Object { $_.name } | Where-Object { $_ -like 'medilink-*' } | Sort-Object -Unique)
    Resultat 'deploiements medilink-*' ($noms.Count -ge 2) ($noms -join ', ')
}
# un formulaire du processus 1 : le BPMN le reference par "camunda-forms:deployment:accueil.form"
$d1 = @($defs.Json | Where-Object { $_.key -eq 'processus1-admission-facturation' })
if ($d1.Count -eq 1) {
    $res = Appeler 'GET' "$moteur/deployment/$($d1[0].deploymentId)/resources"
    $formulaires = @($res.Json | Where-Object { $_.name -like '*.form' } | ForEach-Object { $_.name })
    Resultat 'formulaires du processus 1' ($formulaires.Count -ge 6) "$($formulaires.Count) formulaire(s) : $($formulaires -join ', ')" 'attendu 6 : accueil, regularisation, ouverture-sejour, controle-facture, correction-rejet, encaissement'
}

# ------------------------------------------------------------------ 4. comptes de demonstration
Titre '4. Groupes et comptes de demonstration'
foreach ($g in 'accueil', 'soins', 'facturation', 'pharmacie', 'daf') {
    $r = Appeler 'GET' "$moteur/group/$g"
    if ($g -in 'pharmacie', 'daf') {
        if ($r.Code -eq 200) { Resultat "groupe $g" $true 'present' } else { Avertir "groupe $g" 'absent (cree par setup-users-processus2.ps1, utile pour le processus 2)' }
    } else { Resultat "groupe $g" ($r.Code -eq 200) "HTTP $($r.Code)" 'sur la VM4 : powershell deploy\vm4\deploy-processes.ps1' }
}
foreach ($u in 'accueil1', 'medecin1', 'factu1') {
    $r = Appeler 'GET' "$moteur/user/$u/profile"
    Resultat "compte $u" ($r.Code -eq 200) "HTTP $($r.Code)" 'sur la VM4 : powershell deploy\vm4\deploy-processes.ps1'
}
# mot de passe = identifiant (POC) : verifie l'authentification
$auth = Appeler 'POST' "$moteur/identity/verify" '{"username":"accueil1","password":"accueil1"}'
Resultat 'accueil1 / accueil1 (identity/verify)' ($auth.Code -eq 200 -and $auth.Json.authenticated -eq $true) "HTTP $($auth.Code) $(Court $auth.Texte)"

# ------------------------------------------------------------------ 5. etat du moteur
Titre '5. Instances et incidents (information)'
$inst = Appeler 'GET' "$moteur/process-instance/count"
$inc = Appeler 'GET' "$moteur/incident/count"
Resultat 'instances en cours' ($inst.Code -eq 200) "$($inst.Json.count) instance(s)"
if ($inc.Code -eq 200 -and $inc.Json.count -gt 0) { Avertir 'incidents' "$($inc.Json.count) incident(s) ouvert(s) : voir Cockpit http://${Hote}:8080/camunda/app/cockpit/" } else { Resultat 'incidents' ($inc.Code -eq 200) "$($inc.Json.count) incident(s)" }

# ------------------------------------------------------------------ 6. ecriture : mini processus
if ($Ecriture) {
    Titre '6. Test du moteur (mini processus deploie puis supprime)'
    $cle = 'test-vm4-' + (Get-Date -Format 'HHmmss')
    $bpmn = @"
<?xml version="1.0" encoding="UTF-8"?>
<bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:camunda="http://camunda.org/schema/1.0/bpmn" targetNamespace="medilink-test">
  <bpmn:process id="$cle" isExecutable="true" camunda:historyTimeToLive="1">
    <bpmn:startEvent id="debut" />
    <bpmn:sequenceFlow id="f1" sourceRef="debut" targetRef="fin" />
    <bpmn:endEvent id="fin" />
  </bpmn:process>
</bpmn:definitions>
"@
    $fichier = Join-Path $env:TEMP "$cle.bpmn"
    [IO.File]::WriteAllText($fichier, $bpmn, (New-Object Text.UTF8Encoding $false))
    $idDeploiement = $null
    try {
        $dp = Appeler 'POST' "$moteur/deployment/create" -Formulaire @("deployment-name=$cle", "$cle.bpmn=@$fichier")
        $idDeploiement = $dp.Json.id
        Resultat 'deploiement du mini processus' ($dp.Code -eq 200 -and $idDeploiement) "HTTP $($dp.Code) deploiement $idDeploiement"
        if ($idDeploiement) {
            $st = Appeler 'POST' "$moteur/process-definition/key/$cle/start" '{"variables":{"origine":{"value":"test-vm4","type":"String"}}}'
            Resultat 'demarrage d une instance' ($st.Code -eq 200 -and $st.Json.id) "HTTP $($st.Code) instance $($st.Json.id)"
            if ($st.Json.id) {
                $encore = Appeler 'GET' "$moteur/process-instance/$($st.Json.id)"
                Resultat 'instance terminee (elle va directement a la fin)' ($encore.Code -eq 404) "HTTP $($encore.Code) (404 = plus en cours)"
                $hist = Appeler 'GET' "$moteur/history/process-instance/$($st.Json.id)"
                Resultat 'historique : etat COMPLETED' ($hist.Code -eq 200 -and $hist.Json.state -eq 'COMPLETED') "etat $($hist.Json.state)"
            }
        }
    } finally {
        Remove-Item $fichier -ErrorAction SilentlyContinue
        if ($idDeploiement) {
            $sup = Appeler 'DELETE' "$moteur/deployment/${idDeploiement}?cascade=true"
            Resultat 'suppression du mini processus (cascade)' ($sup.Code -in 200, 204) "HTTP $($sup.Code)"
        }
    }
} else {
    Write-Host ''
    Write-Host '       test d ecriture du moteur non lance (option -Ecriture)' -ForegroundColor DarkGray
}

# ------------------------------------------------------------------ 7. chemin Camunda via Kong
if (-not $SansKong) {
    Titre '7. Camunda via la gateway Kong (VM1)'
    $fichierEnv = Join-Path $racine 'gateway\.env'
    $cleAdmin = ''
    if (Test-Path $fichierEnv) { foreach ($l in Get-Content $fichierEnv) { if ($l -match '^\s*CLE_ADMIN=(.*)$') { $cleAdmin = $Matches[1].Trim() } } }
    if (-not (Test-Port $HoteKong 8000)) {
        Avertir 'Kong' "Kong ne repond pas sur ${HoteKong}:8000 (VM1 arretee ou gateway non demarree) : chemin non verifie"
    } else {
        $k = Appeler 'GET' "http://${HoteKong}:8000/api/workflow/version" -Entetes @("apikey: $cleAdmin")
        if ($k.Code -eq 200 -and $k.Json.version) { Resultat 'GET /api/workflow/version via Kong' $true "HTTP 200 version $($k.Json.version) (Kong -> ${Hote}:8080)" }
        elseif ($k.Code -in 502, 503, 504) { Avertir 'GET /api/workflow/version via Kong' "HTTP $($k.Code) : Kong ne joint pas Camunda (${Hote}:8080). Relancer la gateway : bash deploy/vm1/linux/start-gateway.sh (config pc-4vm.json) puis verifier Tailscale" }
        else { Resultat 'GET /api/workflow/version via Kong' $false "HTTP $($k.Code) $(Court $k.Texte)" }
    }
}

# ------------------------------------------------------------------ 8. agent du panneau
if (-not $SansAgent) {
    Titre '8. Agent du panneau (machine vm4)'
    $jeton = ''
    $fj = Join-Path $racine 'panel\.token'
    if ($env:PANEL_TOKEN) { $jeton = $env:PANEL_TOKEN } elseif (Test-Path $fj) { $jeton = (Get-Content $fj -Raw).Trim() }
    $a = Appeler 'GET' "http://${Hote}:${PortAgent}/api/m/vm4/etat" -Entetes @("X-Panel-Token: $jeton")
    $detail = "HTTP $($a.Code)"
    if ($a.Json -and $a.Json.briques) { $detail += ' ' + ((@($a.Json.briques) | ForEach-Object { "$($_.id)=$($_.etat)" }) -join ', ') }
    Resultat 'agent vm4 : etat' ($a.Code -eq 200) $detail 'HTTP 401/403 = jeton different de celui de la VM4 ; 0 = agent arrete (powershell deploy\vm4\start-agent.ps1)'
}

# ------------------------------------------------------------------ resultat
Write-Host ''
$couleur = if ($script:ko -eq 0) { 'Green' } else { 'Red' }
Write-Host ("Resultat : {0} OK, {1} KO, {2} avertissement(s)" -f $script:ok, $script:ko, $script:avert) -ForegroundColor $couleur
if ($script:ko -gt 0) { exit 1 }
