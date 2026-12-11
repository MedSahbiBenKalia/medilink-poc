# Tests de la VM2 (donnees et messagerie : PostgreSQL, RabbitMQ, Mailpit), a lancer depuis le PC.
#
#   .\deploy\tests\vm2\test-data.ps1                       # lecture seule (ne modifie aucune donnee)
#   .\deploy\tests\vm2\test-data.ps1 -Ecriture             # + envoie un courriel de test a Mailpit puis le supprime
#   .\deploy\tests\vm2\test-data.ps1 -Hote localhost       # donnees sur ce PC (etape 1) au lieu de la VM2
#   .\deploy\tests\vm2\test-data.ps1 -SansAgent            # ne teste pas l'agent du panneau (port 7070)
#
# Ce qui est verifie : ports ouverts ; PostgreSQL (3 bases, tables attendues, comptes) ; RabbitMQ (API de gestion, versions,
# file stock.sous-seuil a titre d'information) ; Mailpit (API, envoi SMTP en mode -Ecriture) ; agent du panneau (machine vm2).
# Le mot de passe PostgreSQL / RabbitMQ est lu dans infra\.env (jamais affiche) ; sinon : -MotDePasse.
# Chaque ligne affiche [OK] ou [KO]. Code de sortie 1 s'il y a un KO.
param(
    [string]$Hote = '100.106.0.3',
    [string]$Utilisateur = '',
    [string]$MotDePasse = '',
    [switch]$Ecriture,
    [switch]$SansAgent
)

$ErrorActionPreference = 'Stop'
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$script:ok = 0
$script:ko = 0

# --- identifiants : infra\.env (ignore par git), sinon parametres, sinon medilink / medilink
$env_ = @{}
$fichierEnv = Join-Path $racine 'infra\.env'
if (Test-Path $fichierEnv) {
    foreach ($l in Get-Content $fichierEnv) { if ($l -match '^\s*([A-Z_]+)\s*=\s*(.*?)\s*$') { $env_[$Matches[1]] = $Matches[2] } }
}
if (-not $Utilisateur) { $Utilisateur = if ($env_['POSTGRES_USER']) { $env_['POSTGRES_USER'] } else { 'medilink' } }
$mdpPg = if ($MotDePasse) { $MotDePasse } elseif ($env_['POSTGRES_PASSWORD']) { $env_['POSTGRES_PASSWORD'] } else { 'medilink' }
$userMq = if ($env_['RABBITMQ_USER']) { $env_['RABBITMQ_USER'] } else { 'medilink' }
$mdpMq = if ($MotDePasse) { $MotDePasse } elseif ($env_['RABBITMQ_PASSWORD']) { $env_['RABBITMQ_PASSWORD'] } else { 'medilink' }

function Resultat([string]$Nom, [bool]$Bon, [string]$Detail = '', [string]$Attendu = '') {
    $ligne = '{0} {1}  -> {2}' -f $(if ($Bon) { '[OK]' } else { '[KO]' }), $Nom, $Detail
    if ($Bon) { $script:ok++; Write-Host $ligne -ForegroundColor Green }
    else {
        $script:ko++; Write-Host $ligne -ForegroundColor Red
        if ($Attendu) { Write-Host "       $Attendu" -ForegroundColor Red }
    }
}

function Titre([string]$t) { Write-Host ''; Write-Host "===== $t" -ForegroundColor Cyan }

function Test-Port([string]$h, [int]$p, [int]$timeoutMs = 4000) {
    $c = New-Object Net.Sockets.TcpClient
    try {
        $r = $c.BeginConnect($h, $p, $null, $null)
        if (-not $r.AsyncWaitHandle.WaitOne($timeoutMs)) { return $false }
        $c.EndConnect($r); return $true
    } catch { return $false } finally { $c.Close() }
}

# Appel HTTP via curl.exe : renvoie Code, Texte, Json
function Appeler([string]$Methode, [string]$Url, [string]$Corps = $null, [string[]]$Entetes = @(), [string]$Compte = '') {
    $sortie = [IO.Path]::GetTempFileName()
    $a = @('-s', '-m', '20', '-o', $sortie, '-w', '%{http_code}', '-X', $Methode, $Url)
    if ($Compte) { $a += @('-u', $Compte) }
    foreach ($e in $Entetes) { $a += @('-H', $e) }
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

Write-Host "Donnees MediLink sur $Hote  (ecriture=$($Ecriture.IsPresent))"

# ------------------------------------------------------------------ 1. ports
Titre '1. Ports ouverts'
$ports = @(@('PostgreSQL', 5432), @('RabbitMQ AMQP', 5672), @('RabbitMQ console', 15672), @('Mailpit SMTP', 1025), @('Mailpit web', 8025))
$ouverts = 0
foreach ($p in $ports) {
    $o = Test-Port $Hote $p[1]
    if ($o) { $ouverts++ }
    Resultat "port $($p[1]) $($p[0])" $o ($(if ($o) { 'ouvert' } else { 'ferme ou injoignable' })) "verifier : bash deploy/vm2/linux/status.sh (sur la VM2), Tailscale, bash deploy/vm2/linux/start-data.sh"
}
if ($ouverts -eq 0) {
    Write-Host "`nAucun port ne repond sur $Hote. Verifier que la VM2 est demarree (Azure), Tailscale, puis start-data.sh." -ForegroundColor Red
    exit 1
}

# ------------------------------------------------------------------ 2. PostgreSQL
Titre '2. PostgreSQL (bases et tables)'
$pg = Join-Path $racine 'services\patient-couverture'
if (-not (Test-Path (Join-Path $pg 'node_modules\pg'))) {
    Write-Host '       module pg absent : faire npm install dans services\patient-couverture. Section ignoree.' -ForegroundColor Yellow
} elseif (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    Write-Host '       Node.js absent. Section ignoree.' -ForegroundColor Yellow
} else {
    $attendues = @{
        soins     = @('patient', 'couverture', 'tarif', 'lit', 'sejour', 'acte')
        pharmacie = @('article', 'stock', 'consommation', 'reception', 'stock_event_outbox')
        gestion   = @('tarif', 'facture', 'facture_ligne', 'encaissement', 'bordereau', 'fournisseur_article', 'commande')
    }
    $js = @'
const { Client } = require('pg');
(async () => {
  const c = new Client({ host: process.env.T_HOTE, port: 5432, user: process.env.T_USER, password: process.env.T_MDP, database: process.env.T_BASE, connectionTimeoutMillis: 8000 });
  await c.connect();
  const t = await c.query("select table_name from information_schema.tables where table_schema='public' order by 1");
  console.log('TABLES=' + t.rows.map((r) => r.table_name).join(','));
  await c.end();
})().catch((e) => { console.log(JSON.stringify({ erreur: String(e.message || e) })); process.exit(2); });
'@
    $fichierJs = Join-Path $env:TEMP 'medilink-test-vm2.js'
    Set-Content -Path $fichierJs -Value $js -Encoding ascii
    try {
        foreach ($base in 'soins', 'pharmacie', 'gestion') {
            $env:T_HOTE = $Hote; $env:T_USER = $Utilisateur; $env:T_MDP = $mdpPg; $env:T_BASE = $base
            $env:NODE_PATH = Join-Path $pg 'node_modules'
            # le script node ecrit tout (resultat ou erreur) sur stdout : pas de 2>&1, qui leve une erreur en PowerShell 5.1
            $sortie = @(& node $fichierJs)
            $code = $LASTEXITCODE
            if ($code -ne 0) { Resultat "base $base" $false "connexion impossible : $(($sortie | Select-Object -Last 1))" 'mauvais mot de passe (infra\.env / -MotDePasse) ou base absente'; continue }
            # liste "TABLES=a,b,c" (pas de JSON : ConvertFrom-Json sur un tableau donne un seul objet en PowerShell 5.1)
            $ligneTables = [string]($sortie | Select-Object -Last 1)
            $tables = @(($ligneTables -replace '^TABLES=', '') -split ',' | Where-Object { $_ })
            $manque = @($attendues[$base] | Where-Object { $tables -notcontains $_ })
            Resultat "base $base : tables" ($manque.Count -eq 0) ("{0} tables ({1})" -f $tables.Count, ($tables -join ', ')) "tables manquantes : $($manque -join ', ')"
        }
    } finally {
        Remove-Item $fichierJs -ErrorAction SilentlyContinue
        Remove-Item Env:\T_HOTE, Env:\T_USER, Env:\T_MDP, Env:\T_BASE, Env:\NODE_PATH -ErrorAction SilentlyContinue
    }
}

# ------------------------------------------------------------------ 3. RabbitMQ
Titre '3. RabbitMQ (API de gestion)'
$mq = "http://${Hote}:15672/api"
$cpt = "${userMq}:${mdpMq}"
$r = Appeler 'GET' "$mq/overview" -Compte $cpt
Resultat 'overview' ($r.Code -eq 200) ("HTTP $($r.Code)" + $(if ($r.Json) { " RabbitMQ $($r.Json.rabbitmq_version), Erlang $($r.Json.erlang_version)" } else { '' })) 'HTTP 401 = mauvais compte (infra\.env) ; autre = console 15672 injoignable'
if ($r.Code -eq 200) {
    $v = Appeler 'GET' "$mq/vhosts" -Compte $cpt
    Resultat 'vhost /' ($v.Code -eq 200 -and (@($v.Json | Where-Object { $_.name -eq '/' }).Count -eq 1)) "HTTP $($v.Code)"
    $q = Appeler 'GET' "$mq/queues" -Compte $cpt
    if ($q.Code -eq 200) {
        $f = @($q.Json | Where-Object { $_.name -eq 'stock.sous-seuil' })
        Resultat 'liste des files' $true ("{0} file(s)" -f @($q.Json).Count)
        if ($f.Count -eq 1) { Write-Host "       file stock.sous-seuil : $($f[0].messages) message(s), $($f[0].consumers) consommateur(s)" -ForegroundColor DarkGray }
        else { Write-Host '       file stock.sous-seuil absente (creee au 1er message du service Stock ou au 1er demarrage de l ESB Gestion)' -ForegroundColor DarkGray }
    } else { Resultat 'liste des files' $false "HTTP $($q.Code)" }
}

# ------------------------------------------------------------------ 4. Mailpit
Titre '4. Mailpit'
$mp = "http://${Hote}:8025/api/v1"
$i = Appeler 'GET' "$mp/info"
Resultat 'api info' ($i.Code -eq 200) ("HTTP $($i.Code)" + $(if ($i.Json) { " version $($i.Json.Version)" } else { '' }))
$avant = Appeler 'GET' "$mp/messages?limit=1"
if ($avant.Code -eq 200) { Resultat 'boite de reception' $true "$($avant.Json.total) message(s)" } else { Resultat 'boite de reception' $false "HTTP $($avant.Code)" }

if ($Ecriture -and $avant.Code -eq 200) {
    $sujet = "Test VM2 $(Get-Date -Format 'HHmmss')"
    try {
        $smtp = New-Object Net.Mail.SmtpClient($Hote, 1025)
        $smtp.Timeout = 15000
        $smtp.Send('test-vm2@medilink.local', 'destinataire@medilink.local', $sujet, 'Courriel de test du script deploy\tests\vm2\test-data.ps1')
        Resultat 'envoi SMTP (1025)' $true $sujet
        Start-Sleep -Seconds 1
        $requete = 'subject:"' + $sujet + '"'
        $apres = Appeler 'GET' ("$mp/search?query=" + [uri]::EscapeDataString($requete))
        $trouve = ($apres.Code -eq 200 -and $apres.Json -and @($apres.Json.messages).Count -ge 1)
        Resultat 'courriel recu par Mailpit' $trouve "HTTP $($apres.Code)"
        if ($trouve) {
            $ids = @($apres.Json.messages | ForEach-Object { $_.ID })
            $d = Appeler 'DELETE' "$mp/messages" -Corps (@{ IDs = $ids } | ConvertTo-Json -Compress)
            Resultat 'suppression du courriel de test' ($d.Code -eq 200) "HTTP $($d.Code)"
        }
    } catch {
        Resultat 'envoi SMTP (1025)' $false $_.Exception.Message 'port 1025 ferme ? (Mailpit)'
    }
}

# ------------------------------------------------------------------ 5. agent du panneau
if (-not $SansAgent) {
    Titre '5. Agent du panneau (machine vm2)'
    $jeton = ''
    $fj = Join-Path $racine 'panel\.token'
    if ($env:PANEL_TOKEN) { $jeton = $env:PANEL_TOKEN } elseif (Test-Path $fj) { $jeton = (Get-Content $fj -Raw).Trim() }
    $a = Appeler 'GET' "http://${Hote}:7070/api/m/vm2/etat" -Entetes @("X-Panel-Token: $jeton")
    $detail = "HTTP $($a.Code)"
    if ($a.Json -and $a.Json.briques) { $detail += ' ' + ((@($a.Json.briques) | ForEach-Object { "$($_.id)=$($_.etat)" }) -join ', ') }
    Resultat 'agent vm2 : etat' ($a.Code -eq 200) $detail 'HTTP 401/403 = jeton different de celui de la VM2 ; 0 = agent arrete (bash deploy/vm2/linux/start-agent.sh)'
}

# ------------------------------------------------------------------ resultat
Write-Host ''
$couleur = if ($script:ko -eq 0) { 'Green' } else { 'Red' }
Write-Host ("Resultat : {0} OK, {1} KO" -f $script:ok, $script:ko) -ForegroundColor $couleur
if ($script:ko -gt 0) { exit 1 }
