# Tests de la gateway Kong qui tourne sur la VM1 (a cote des 6 services), a lancer depuis le PC.
#
#   .\deploy\tests\vm1\test-gateway.ps1                      # configuration, refus 401/403, passage vers les vraies briques, limite de debit
#   .\deploy\tests\vm1\test-gateway.ps1 -SansRafale          # sans la rafale de 12 requetes (qui declenche volontairement des 429)
#   .\deploy\tests\vm1\test-gateway.ps1 -Hote localhost      # Kong sur ce PC (Docker Desktop)
#
# Verifie : ports 8000 / 8001 ; API d'administration (10 services, 10 routes, 5 consommateurs, plugins key-auth, acl,
# rate-limiting, correlation-id, file-log) ; 401 sans cle ou avec une cle inconnue ; 403 pour un role non autorise ;
# passage jusqu'aux vraies briques (reponse identique a un appel direct, en-tetes Via et X-Correlation-ID) ;
# ESB et Camunda (en avertissement s'ils sont arretes) ; 429 sur une rafale.
# Les cles d'API sont lues dans gateway\.env. Chaque ligne affiche [OK], [KO] ou [AVERT]. Code de sortie 1 s'il y a un KO.
# Pendant le test, suivre les requetes en direct sur la VM1 : bash deploy/vm1/linux/logs-kong.sh
param(
    [string]$Hote = '100.106.0.2',
    [string]$HoteBriques = '',
    [switch]$SansRafale
)

$ErrorActionPreference = 'Stop'
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
if (-not $HoteBriques) { $HoteBriques = $Hote }   # les 6 services tournent sur la meme machine que Kong
$kong = "http://${Hote}:8000"
$admin = "http://${Hote}:8001"
$script:ok = 0; $script:ko = 0; $script:avert = 0

# --- cles d'API : gateway\.env (ignore par git), sinon .env.example
$fichierEnv = Join-Path $racine 'gateway\.env'
if (-not (Test-Path $fichierEnv)) { $fichierEnv = Join-Path $racine 'gateway\.env.example' }
$conf = @{}
foreach ($l in Get-Content $fichierEnv) { if ($l -match '^\s*([A-Z_0-9]+)=(.*)$') { $conf[$Matches[1]] = $Matches[2].Trim() } }
$cles = [ordered]@{ accueil = $conf['CLE_ACCUEIL']; soins = $conf['CLE_SOINS']; facturation = $conf['CLE_FACTURATION']; pharmacie = $conf['CLE_PHARMACIE']; admin = $conf['CLE_ADMIN'] }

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

# Appel HTTP via curl.exe : Code, Texte, Entetes (noms en minuscules). La pause reste sous la limite de debit (5 req/s par role).
function Appeler([string]$Url, [string]$Cle = '', [int]$PauseMs = 250) {
    if ($PauseMs -gt 0) { Start-Sleep -Milliseconds $PauseMs }
    $sortie = [IO.Path]::GetTempFileName(); $entetes = [IO.Path]::GetTempFileName()
    $a = @('-s', '-m', '20', '-o', $sortie, '-D', $entetes, '-w', '%{http_code}', $Url)
    if ($Cle) { $a += @('-H', "apikey: $Cle") }
    $code = & curl.exe @a
    $texte = [IO.File]::ReadAllText($sortie)
    $h = @{}
    foreach ($l in [IO.File]::ReadAllLines($entetes)) { if ($l -match '^([^:\s]+):\s*(.*)$') { $h[$Matches[1].ToLower()] = $Matches[2].Trim() } }
    Remove-Item $sortie, $entetes -ErrorAction SilentlyContinue
    $json = $null
    try { $json = $texte | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Code = [int]$code; Texte = $texte; Json = $json; Entetes = $h }
}
function Court([string]$t) { $c = ($t -replace '\s+', ' '); if ($c.Length -gt 80) { return $c.Substring(0, 80) + '...' } return $c }

Write-Host "Gateway Kong sur $Hote  (cles : $(Split-Path $fichierEnv -Leaf), rafale=$(-not $SansRafale.IsPresent))"

# ------------------------------------------------------------------ 1. ports
Titre '1. Ports'
$ouverts = 0
foreach ($p in @(@('proxy', 8000), @('administration', 8001))) {
    $o = Test-Port $Hote $p[1]
    if ($o) { $ouverts++ }
    Resultat "port $($p[1]) Kong $($p[0])" $o ($(if ($o) { 'ouvert' } else { 'ferme ou injoignable' })) 'sur la VM1 : bash deploy/vm1/linux/status.sh puis bash deploy/vm1/linux/start-gateway.sh'
}
if ($ouverts -eq 0) { Write-Host "`nKong ne repond pas sur $Hote. Verifier Tailscale, la VM1 et : bash deploy/vm1/linux/start-gateway.sh" -ForegroundColor Red; exit 1 }

# ------------------------------------------------------------------ 2. configuration chargee
Titre '2. Configuration chargee (API d administration)'
$s = Appeler "$admin/status" -PauseMs 0
Resultat 'status' ($s.Code -eq 200) "HTTP $($s.Code)"
$sv = Appeler "$admin/services" -PauseMs 0
$nbSv = if ($sv.Json) { @($sv.Json.data).Count } else { 0 }
Resultat 'services' ($nbSv -eq 10) "$nbSv service(s)" 'attendu 10 (patient, couverture, sejours, lits, stocks, facturation, commandes, camunda, esb-soins, esb-gestion)'
if ($sv.Json) {
    foreach ($x in @($sv.Json.data)) { Write-Host ('         {0,-22} -> {1}://{2}:{3}{4}' -f $x.name, $x.protocol, $x.host, $x.port, $x.path) -ForegroundColor DarkGray }
}
$rt = Appeler "$admin/routes" -PauseMs 0
Resultat 'routes' ($rt.Json -and @($rt.Json.data).Count -eq 10) "$(if ($rt.Json) { @($rt.Json.data).Count } else { 0 }) route(s)"
$co = Appeler "$admin/consumers" -PauseMs 0
Resultat 'consommateurs (roles)' ($co.Json -and @($co.Json.data).Count -eq 5) "$(if ($co.Json) { (@($co.Json.data) | ForEach-Object { $_.username }) -join ', ' })"
$pl = Appeler "$admin/plugins" -PauseMs 0
$noms = if ($pl.Json) { @($pl.Json.data | ForEach-Object { $_.name } | Sort-Object -Unique) } else { @() }
foreach ($n in 'key-auth', 'acl', 'rate-limiting', 'correlation-id', 'file-log') {
    $aide = if ($n -eq 'file-log') { 'file-log absent : git pull puis bash deploy/vm1/linux/start-gateway.sh (le journal de logs-kong.sh en depend)' } else { '' }
    Resultat "plugin $n" ($noms -contains $n) $(if ($noms -contains $n) { 'actif' } else { 'absent' }) $aide
}

# ------------------------------------------------------------------ 3. refus
Titre '3. Refus (401 sans cle valide)'
$r = Appeler "$kong/api/patients/IPG-0001"
Resultat 'sans cle' ($r.Code -eq 401) "HTTP $($r.Code) $(Court $r.Texte)"
$r = Appeler "$kong/api/patients/IPG-0001" 'cle-pirate'
Resultat 'cle inconnue' ($r.Code -eq 401) "HTTP $($r.Code) $(Court $r.Texte)"

# ------------------------------------------------------------------ 4. droits par role, vers les vraies briques
Titre '4. Droits par role et passage vers les briques'
# chemin Kong, roles autorises, code renvoye par la brique pour ce chemin (la brique repond vraiment : 200 ou 404 attendu)
$cas = @(
    @{ Chemin = '/api/patients/IPG-0001'; Roles = @('accueil', 'soins', 'admin'); Brique = 200 },
    @{ Chemin = '/api/couvertures/IPG-9999'; Roles = @('accueil', 'admin'); Brique = 404 },
    @{ Chemin = '/api/lits/libres'; Roles = @('accueil', 'soins', 'admin'); Brique = 200 },
    @{ Chemin = '/api/sejours/SEJ-9999'; Roles = @('accueil', 'soins', 'admin'); Brique = 404 },
    @{ Chemin = '/api/stocks/AMOX1G'; Roles = @('soins', 'pharmacie', 'admin'); Brique = 200 },
    @{ Chemin = '/api/factures/FAC-9999'; Roles = @('facturation', 'admin'); Brique = 404 },
    @{ Chemin = '/api/commandes/CMD-9999'; Roles = @('pharmacie', 'facturation', 'admin'); Brique = 404 }
)
foreach ($c in $cas) {
    foreach ($role in $cles.Keys) {
        $r = Appeler "$kong$($c.Chemin)" $cles[$role]
        $autorise = $c.Roles -contains $role
        $lib = '{0,-12} {1,-26} -> {2}' -f $role, $c.Chemin, $r.Code
        if (-not $autorise) { Resultat $lib ($r.Code -eq 403) '(refus attendu : 403)' "attendu 403, recu $($r.Code)" }
        else { Resultat $lib ($r.Code -eq $c.Brique) "(la brique a repondu, attendu $($c.Brique))" "attendu $($c.Brique), recu $($r.Code) : $(Court $r.Texte)" }
    }
}

# ------------------------------------------------------------------ 5. transmission fidele
Titre '5. Transmission fidele (meme reponse que l appel direct a la brique)'
$viaKong = Appeler "$kong/api/patients/IPG-0001" $cles['accueil']
$direct = Appeler "http://${HoteBriques}:8091/patients/IPG-0001" -PauseMs 0
Resultat 'corps via Kong = corps direct' ($viaKong.Code -eq 200 -and $direct.Code -eq 200 -and $viaKong.Texte -eq $direct.Texte) "Kong HTTP $($viaKong.Code), direct HTTP $($direct.Code)" "reponse directe : $(Court $direct.Texte)"
Resultat 'en-tete Via (passe par Kong)' ($viaKong.Entetes.ContainsKey('via') -and $viaKong.Entetes['via'] -match 'kong') "Via: $($viaKong.Entetes['via'])"
Resultat 'en-tete X-Correlation-ID' ($viaKong.Entetes.ContainsKey('x-correlation-id')) "$($viaKong.Entetes['x-correlation-id'])"
Resultat 'latence amont annoncee' ($viaKong.Entetes.ContainsKey('x-kong-upstream-latency')) "X-Kong-Upstream-Latency: $($viaKong.Entetes['x-kong-upstream-latency']) ms"
Resultat 'limite de debit annoncee' ($viaKong.Entetes.ContainsKey('x-ratelimit-limit-second')) "X-RateLimit-Limit-Second: $($viaKong.Entetes['x-ratelimit-limit-second'])"

# ------------------------------------------------------------------ 6. ESB et Camunda (autres machines)
Titre '6. Routes vers l ESB et Camunda (sur le PC : avertissement si arretes)'
foreach ($x in @(@('/api/workflow/engine', 'Camunda'), @('/api/esb-soins/health', 'ESB Soins'), @('/api/esb-gestion/health', 'ESB Gestion'))) {
    $r = Appeler "$kong$($x[0])" $cles['admin']
    if ($r.Code -in 502, 503, 504) { Avertir "$($x[1]) $($x[0])" "HTTP $($r.Code) : Kong a laisse passer mais la brique ne repond pas (arretee ou injoignable depuis la VM1)" }
    elseif ($r.Code -in 401, 403, 429) { Resultat "$($x[1]) $($x[0])" $false "HTTP $($r.Code)" 'refus inattendu pour la cle admin' }
    else { Resultat "$($x[1]) $($x[0])" $true "HTTP $($r.Code) (la brique a repondu)" }
}

# ------------------------------------------------------------------ 7. limite de debit
if (-not $SansRafale) {
    Titre '7. Limite de debit (rafale de 12 requetes en parallele, attendu au moins un 429)'
    Start-Sleep -Seconds 1
    # 12 requetes EN PARALLELE (curl --parallel) : sur le reseau chaque appel dure ~300 ms, des requetes l'une apres l'autre
    # resteraient sous 5 par seconde et ne declencheraient jamais la limite
    $argsCurl = @('-s', '--parallel', '--parallel-max', '12', '-w', '%{http_code}\n', '-H', "apikey: $($cles['admin'])")
    foreach ($i in 1..12) { $argsCurl += @('-o', 'NUL', "$kong/api/lits/libres") }
    $codes = @(& curl.exe @argsCurl | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
    $n429 = @($codes | Where-Object { $_ -eq 429 }).Count
    Resultat 'rafale de 12 requetes' ($n429 -gt 0) "codes : $($codes -join ' ')  ($n429 x 429)" 'aucun 429 : la limite de debit est-elle active (RATE_LIMIT_SECOND dans gateway\.env) ?'
    Start-Sleep -Seconds 2
    $apres = Appeler "$kong/api/lits/libres" $cles['admin']
    Resultat 'retour a la normale apres la rafale' ($apres.Code -eq 200) "HTTP $($apres.Code)"
} else {
    Write-Host '       rafale non testee (-SansRafale)' -ForegroundColor DarkGray
}

# ------------------------------------------------------------------ resultat
Write-Host ''
$couleur = if ($script:ko -eq 0) { 'Green' } else { 'Red' }
Write-Host ("Resultat : {0} OK, {1} KO, {2} avertissement(s)" -f $script:ok, $script:ko, $script:avert) -ForegroundColor $couleur
if ($script:ko -gt 0) { exit 1 }
