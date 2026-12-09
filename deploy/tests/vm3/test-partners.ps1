# Tests de la VM3 (partenaires : faux CNAM SOAP 8101, Assureur 8102, Portail CNAM 8103, Fournisseur 8104), a lancer depuis le PC.
#
#   .\deploy\tests\vm3\test-partners.ps1                       # ne modifie rien d'important (les partenaires sont des faux)
#   .\deploy\tests\vm3\test-partners.ps1 -Ecriture             # + depose un bordereau sur le Portail CNAM (declenche le callback vers l'ESB Gestion)
#   .\deploy\tests\vm3\test-partners.ps1 -Hote localhost       # partenaires sur ce PC (etapes 1 et 2) au lieu de la VM3
#   .\deploy\tests\vm3\test-partners.ps1 -SansAgent            # ne teste pas l'agent du panneau (port 7070)
#
# Verifie : ports ; CNAM SOAP (WSDL, CN-100001 valide, CN-100002 invalide, CN-100004 valide) ; Assureur (STAR / ST-300003 valide,
# autre invalide) ; Fournisseur (commande recue) ; Portail CNAM (page d'accueil ; bordereau en -Ecriture) ; agent du panneau (machine vm3).
# Chaque ligne affiche [OK] ou [KO]. Code de sortie 1 s'il y a un KO.
param(
    [string]$Hote = '100.106.0.4',
    [switch]$Ecriture,
    [switch]$SansAgent
)

$ErrorActionPreference = 'Stop'
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$script:ok = 0
$script:ko = 0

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
function Appeler([string]$Methode, [string]$Url, [string]$Corps = $null, [string]$Type = 'application/json', [string[]]$Entetes = @()) {
    $sortie = [IO.Path]::GetTempFileName()
    $a = @('-s', '-m', '20', '-o', $sortie, '-w', '%{http_code}', '-X', $Methode, $Url)
    foreach ($e in $Entetes) { $a += @('-H', $e) }
    $fichier = $null
    if ($Corps) {
        $fichier = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($fichier, $Corps, (New-Object Text.UTF8Encoding $false))
        $a += @('-H', "Content-Type: $Type", '--data-binary', "@$fichier")
    }
    $code = & curl.exe @a
    $texte = [IO.File]::ReadAllText($sortie)
    Remove-Item $sortie -ErrorAction SilentlyContinue
    if ($fichier) { Remove-Item $fichier -ErrorAction SilentlyContinue }
    $json = $null
    try { $json = $texte | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Code = [int]$code; Texte = $texte; Json = $json }
}

function Court([string]$t) { $c = ($t -replace '\s+', ' '); if ($c.Length -gt 90) { return $c.Substring(0, 90) + '...' } return $c }

# Appel SOAP verifierDroits : renvoie droitsValides (true / false) ou $null si pas de reponse exploitable
function Appeler-Soap([string]$Numero) {
    $enveloppe = '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns:d="urn:medilink:cnam:droits"><soapenv:Body><d:verifierDroitsRequest><d:numeroAssure>' + $Numero + '</d:numeroAssure></d:verifierDroitsRequest></soapenv:Body></soapenv:Envelope>'
    $r = Appeler 'POST' "http://${Hote}:8101/cnam/droits" $enveloppe 'text/xml' @('SOAPAction: "verifierDroits"')
    $valeur = $null
    if ($r.Texte -match 'droitsValides>\s*(true|false)\s*<') { $valeur = $Matches[1] }
    return [pscustomobject]@{ Code = $r.Code; Valide = $valeur; Texte = $r.Texte }
}

Write-Host "Partenaires MediLink sur $Hote  (ecriture=$($Ecriture.IsPresent))"

# ------------------------------------------------------------------ 1. ports
Titre '1. Ports ouverts'
$ouverts = 0
foreach ($p in @(@('CNAM SOAP', 8101), @('Assureur', 8102), @('Portail CNAM', 8103), @('Fournisseur', 8104))) {
    $o = Test-Port $Hote $p[1]
    if ($o) { $ouverts++ }
    Resultat "port $($p[1]) $($p[0])" $o ($(if ($o) { 'ouvert' } else { 'ferme ou injoignable' })) 'verifier : powershell deploy\vm3\status.ps1 (sur la VM3), Tailscale, deploy\vm3\start-partners.ps1'
}
if ($ouverts -eq 0) {
    Write-Host "`nAucun partenaire ne repond sur $Hote. Verifier que la VM3 est demarree (Azure), Tailscale et le pare-feu Windows, puis start-partners.ps1." -ForegroundColor Red
    exit 1
}

# ------------------------------------------------------------------ 2. CNAM SOAP
Titre '2. CNAM SOAP (SoapUI)'
$w = Appeler 'GET' "http://${Hote}:8101/cnam/droits?wsdl"
Resultat 'WSDL' ($w.Code -eq 200 -and $w.Texte -match 'verifierDroits') "HTTP $($w.Code) $(Court $w.Texte)" 'le WSDL doit annoncer l operation verifierDroits'
foreach ($cas in @(@('CN-100001', 'true', 'droits valides'), @('CN-100002', 'false', 'droits invalides'), @('CN-100004', 'true', 'droits valides'))) {
    $s = Appeler-Soap $cas[0]
    Resultat "verifierDroits $($cas[0]) ($($cas[2]))" ($s.Valide -eq $cas[1]) "HTTP $($s.Code) droitsValides=$($s.Valide)" "attendu droitsValides=$($cas[1]) ; reponse : $(Court $s.Texte)"
}

# ------------------------------------------------------------------ 3. Assureur
Titre '3. Assureur (Mockoon, 8102)'
$r = Appeler 'GET' "http://${Hote}:8102/assureurs/STAR/droits/ST-300003"
Resultat 'STAR / ST-300003 : droits valides' ($r.Code -eq 200 -and $r.Json -and $r.Json.droitsValides -eq $true) "HTTP $($r.Code) $(Court $r.Texte)"
$r = Appeler 'GET' "http://${Hote}:8102/assureurs/STAR/droits/ST-000000"
Resultat 'STAR / ST-000000 : droits invalides' ($r.Code -eq 200 -and $r.Json -and $r.Json.droitsValides -eq $false) "HTTP $($r.Code) $(Court $r.Texte)"

# ------------------------------------------------------------------ 4. Fournisseur
Titre '4. Fournisseur (Mockoon, 8104)'
$corps = @{ commandeId = 'CMD-TEST'; articles = @(@{ codeArticle = 'AMOX1G'; quantite = 10 }) } | ConvertTo-Json -Depth 4 -Compress
$r = Appeler 'POST' "http://${Hote}:8104/fournisseurs/commandes" $corps
Resultat 'commande fournisseur recue' ($r.Code -eq 200) "HTTP $($r.Code) $(Court $r.Texte)"

# ------------------------------------------------------------------ 5. Portail CNAM
Titre '5. Portail CNAM (Mockoon, 8103)'
$r = Appeler 'GET' "http://${Hote}:8103/"
Resultat 'page d accueil' ($r.Code -eq 200) "HTTP $($r.Code)"
if ($Ecriture) {
    $bordereau = '<bordereau><dossier><ipg>IPG-0001</ipg></dossier><version>1</version></bordereau>'
    $r = Appeler 'POST' "http://${Hote}:8103/portail/bordereaux" $bordereau 'application/xml'
    Resultat 'depot d un bordereau (acceptation)' ($r.Code -eq 202) "HTTP $($r.Code) $(Court $r.Texte)" 'le portail rappelle ensuite l ESB Gestion (/cnam/reponses) : ESB arrete = callback perdu, sans effet sur ce test'
} else {
    Write-Host '       depot de bordereau non teste (option -Ecriture : declenche un callback vers l ESB Gestion)' -ForegroundColor DarkGray
}

# ------------------------------------------------------------------ 6. agent du panneau
if (-not $SansAgent) {
    Titre '6. Agent du panneau (machine vm3)'
    $jeton = ''
    $fj = Join-Path $racine 'panel\.token'
    if ($env:PANEL_TOKEN) { $jeton = $env:PANEL_TOKEN } elseif (Test-Path $fj) { $jeton = (Get-Content $fj -Raw).Trim() }
    $a = Appeler 'GET' "http://${Hote}:7070/api/m/vm3/etat" -Entetes @("X-Panel-Token: $jeton")
    $detail = "HTTP $($a.Code)"
    if ($a.Json -and $a.Json.briques) { $detail += ' ' + ((@($a.Json.briques) | ForEach-Object { "$($_.id)=$($_.etat)" }) -join ', ') }
    Resultat 'agent vm3 : etat' ($a.Code -eq 200) $detail 'HTTP 401/403 = jeton different de celui de la VM3 ; 0 = agent arrete (powershell deploy\vm3\start-agent.ps1)'
}

# ------------------------------------------------------------------ resultat
Write-Host ''
$couleur = if ($script:ko -eq 0) { 'Green' } else { 'Red' }
Write-Host ("Resultat : {0} OK, {1} KO" -f $script:ok, $script:ko) -ForegroundColor $couleur
if ($script:ko -gt 0) { exit 1 }
