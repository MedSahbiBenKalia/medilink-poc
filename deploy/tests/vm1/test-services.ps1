# Tests des 6 services MediLink (Patient, Couverture, Sejour, Stock, Facturation, Commandes), a lancer depuis le PC.
#
#   .\deploy\tests\test-services.ps1                       # lecture seule + erreurs de validation (ne modifie aucune donnee)
#   .\deploy\tests\test-services.ps1 -Ecriture             # + cree patient, factures, bordereau, commande (donnees de test)
#   .\deploy\tests\test-services.ps1 -Sejour               # + ouvre un sejour, actes, consommation, reception, sortie (ESB Soins requis)
#   .\deploy\tests\test-services.ps1 -Esb                  # + verification des droits via l'ESB Soins et la CNAM (ESB requis)
#   .\deploy\tests\test-services.ps1 -Ecriture -Sejour -Esb
#   .\deploy\tests\test-services.ps1 -Hote localhost       # services sur ce PC au lieu de Railway
#
# Chaque ligne affiche [OK] ou [KO] avec le code HTTP recu et un extrait de la reponse. Code de sortie 1 s'il y a un KO.
param(
    [string]$Hote = '100.106.0.2',
    [switch]$Ecriture,
    [switch]$Sejour,
    [switch]$Esb
)

$ErrorActionPreference = 'Stop'
$script:ok = 0
$script:ko = 0
$pat = "http://${Hote}:8091"
$cou = "http://${Hote}:8092"
$sej = "http://${Hote}:8093"
$sto = "http://${Hote}:8094"
$fac = "http://${Hote}:8095"
$com = "http://${Hote}:8096"
$aujourdhui = (Get-Date).ToString('yyyy-MM-dd')

function Appeler([string]$Methode, [string]$Url, $Corps = $null) {
    $sortie = [IO.Path]::GetTempFileName()
    $argsCurl = @('-s', '-m', '30', '-o', $sortie, '-w', '%{http_code}', '-X', $Methode, $Url)
    $fichier = $null
    if ($null -ne $Corps) {
        $fichier = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($fichier, ($Corps | ConvertTo-Json -Depth 6 -Compress), (New-Object Text.UTF8Encoding $false))
        $argsCurl += @('-H', 'Content-Type: application/json', '--data-binary', "@$fichier")
    }
    $code = & curl.exe @argsCurl
    $texte = [IO.File]::ReadAllText($sortie)
    Remove-Item $sortie -ErrorAction SilentlyContinue
    if ($fichier) { Remove-Item $fichier -ErrorAction SilentlyContinue }
    $json = $null
    try { $json = $texte | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Code = [int]$code; Texte = $texte; Json = $json }
}

# Attendu : un code ("200") ou plusieurs ("200,201")
function Tester([string]$Nom, [string]$Methode, [string]$Url, [string]$Attendu, $Corps = $null) {
    $r = Appeler $Methode $Url $Corps
    $bon = ($Attendu -split ',') -contains [string]$r.Code
    $court = ($r.Texte -replace '\s+', ' ')
    if ($court.Length -gt 100) { $court = $court.Substring(0, 100) + '...' }
    $ligne = '{0} {1,3} {2,-6} {3}  -> {4}' -f $(if ($bon) { '[OK]' } else { '[KO]' }), $r.Code, $Methode, $Nom, $court
    if ($bon) {
        $script:ok++
        Write-Host $ligne -ForegroundColor Green
    } else {
        $script:ko++
        Write-Host $ligne -ForegroundColor Red
        Write-Host "       attendu : $Attendu   ($Url)" -ForegroundColor Red
    }
    return $r
}

function Titre([string]$t) { Write-Host ''; Write-Host "===== $t" -ForegroundColor Cyan }

Write-Host "Services MediLink sur $Hote  (ecriture=$($Ecriture.IsPresent) sejour=$($Sejour.IsPresent) esb=$($Esb.IsPresent))"

# ------------------------------------------------------------------ 1. sante
Titre '1. Sante des 6 services'
$vivants = 0
foreach ($s in @(@('Patient', $pat), @('Couverture', $cou), @('Sejour', $sej), @('Stock', $sto), @('Facturation', $fac), @('Commandes', $com))) {
    $r = Tester "health $($s[0])" 'GET' "$($s[1])/health" '200'
    if ($r.Code -eq 200) { $vivants++ }
}
if ($vivants -eq 0) {
    Write-Host "`nAucun service ne repond sur $Hote. Verifier : bash deploy/vm1/linux/status.sh (sur Railway) et Tailscale." -ForegroundColor Red
    exit 1
}

# ------------------------------------------------------------------ 2. lecture
Titre '2. Lecture (donnees de demonstration)'
foreach ($i in 1..4) { [void](Tester "patient IPG-000$i" 'GET' "$pat/patients/IPG-000$i" '200') }
[void](Tester 'patient par CIN 08123456' 'GET' "$pat/patients?cin=08123456" '200')
[void](Tester 'patient inconnu IPG-9999' 'GET' "$pat/patients/IPG-9999" '404')
[void](Tester 'recherche sans CIN' 'GET' "$pat/patients" '400')
[void](Tester 'couverture inconnue IPG-9999' 'GET' "$cou/couvertures/IPG-9999" '404')
[void](Tester 'lits libres' 'GET' "$sej/lits/libres" '200')
[void](Tester 'lits libres CHIRURGIE' 'GET' "$sej/lits/libres?service=CHIRURGIE" '200')
[void](Tester 'sejour inconnu SEJ-9999' 'GET' "$sej/sejours/SEJ-9999" '404')
[void](Tester 'stock complet' 'GET' "$sto/stocks" '200')
[void](Tester 'stock PARA500' 'GET' "$sto/stocks/PARA500" '200')
[void](Tester 'stock AMOX1G' 'GET' "$sto/stocks/AMOX1G" '200')
[void](Tester 'stock article inconnu' 'GET' "$sto/stocks/INEXISTANT" '404')
[void](Tester 'consommations SEJ-0001' 'GET' "$sto/consommations?sejourId=SEJ-0001" '200')
[void](Tester 'facture inconnue' 'GET' "$fac/factures/FAC-9999" '404')
[void](Tester 'commande inconnue' 'GET' "$com/commandes/CMD-9999" '404')
foreach ($s in @(@('Patient', $pat), @('Couverture', $cou), @('Sejour', $sej), @('Stock', $sto), @('Facturation', $fac), @('Commandes', $com))) {
    [void](Tester "route inconnue $($s[0])" 'GET' "$($s[1])/route-inexistante" '404')
}

# ------------------------------------------------------------------ 3. validation (aucune donnee creee)
Titre '3. Erreurs de validation (400 / 404 attendus, rien n est cree)'
[void](Tester 'patient invalide (CIN trop court)' 'POST' "$pat/patients" '400' @{ cin = '123'; nom = 'Test'; prenom = 'Invalide'; typeCouverture = 'ASSUREUR'; numeroAssure = 'ST-1' })
[void](Tester 'verification sans ipg' 'POST' "$cou/couvertures/verification" '400' @{})
[void](Tester 'sejour sans champs' 'POST' "$sej/sejours" '400' @{})
[void](Tester 'sejour patient inconnu' 'POST' "$sej/sejours" '404' @{ ipg = 'IPG-9999'; service = 'CHIRURGIE'; litId = 'L-11' })
[void](Tester 'consommation sans sejourId' 'POST' "$sto/consommations" '400' @{})
[void](Tester 'consommation article inconnu' 'POST' "$sto/consommations" '404' @{ sejourId = 'SEJ-0001'; codeArticle = 'INCONNU'; quantite = 1 })
[void](Tester 'reception article inconnu' 'POST' "$sto/receptions" '404' @{ codeArticle = 'INCONNU'; quantite = 10 })
[void](Tester 'facture sans champs' 'POST' "$fac/factures" '400' @{ ipg = 'IPG-0001' })
[void](Tester 'commande article inconnu' 'POST' "$com/commandes/proposition" '404' @{ codeArticle = 'NOPE'; stockActuel = 1; seuil = 2 })
[void](Tester 'commande statut invalide' 'PUT' "$com/commandes/CMD-9999/statut" '400' @{ statut = 'BIDON' })

# ------------------------------------------------------------------ 4. droits via l'ESB
if ($Esb) {
    Titre '4. Verification des droits (Service Couverture -> ESB Soins -> CNAM / assureur)'
    foreach ($i in 1..4) { [void](Tester "droits IPG-000$i" 'POST' "$cou/couvertures/verification" '200' @{ ipg = "IPG-000$i" }) }
    [void](Tester 'droits IPG-9999 (inconnu)' 'POST' "$cou/couvertures/verification" '404' @{ ipg = 'IPG-9999' })
    [void](Tester 'couverture enregistree IPG-0001' 'GET' "$cou/couvertures/IPG-0001" '200')
}

# ------------------------------------------------------------------ 5. ecriture
$ipgTest = 'IPG-0001'
if ($Ecriture) {
    Titre '5a. Patient (cree un patient de test)'
    $cin = '09' + (Get-Random -Minimum 100000 -Maximum 999999)
    $corpsPatient = @{ cin = $cin; nom = 'Haddad'; prenom = 'Yasmine'; dateNaissance = '1995-02-14'; telephone = '+21620555666'; email = 'yasmine@test.tn'; typeCouverture = 'CNAM'; numeroAssure = 'CN-100005'; assureur = $null }
    $r = Tester "creer patient CIN $cin" 'POST' "$pat/patients" '201' $corpsPatient
    if ($r.Json -and $r.Json.ipg) {
        $ipgTest = $r.Json.ipg
        Write-Host "       IPG genere : $ipgTest" -ForegroundColor DarkGray
        [void](Tester 'meme CIN deja connu' 'POST' "$pat/patients" '409' $corpsPatient)
        [void](Tester 'modifier le telephone (PATCH)' 'PATCH' "$pat/patients/$ipgTest" '200' @{ telephone = '+21629999999' })
        [void](Tester 'relire le patient' 'GET' "$pat/patients/$ipgTest" '200')
    }

    Titre '5b. Facturation (cree des factures et un bordereau)'
    $r = Tester 'facture IPG-0001 (1200 DT)' 'POST' "$fac/factures" '201' @{ ipg = 'IPG-0001'; sejourId = 'SEJ-0001'; dateSortie = $aujourdhui; numeroAssure = 'CN-100001'; organisme = 'CNAM'; actes = @(@{ codeActe = 'CHIR-A'; quantite = 1; prixUnitaire = 800 }, @{ codeActe = 'NUIT'; quantite = 2; prixUnitaire = 200 }) }
    $factureId = if ($r.Json) { $r.Json.factureId } else { $null }
    if ($factureId) {
        Write-Host "       facture : $factureId" -ForegroundColor DarkGray
        [void](Tester 'relire la facture' 'GET' "$fac/factures/$factureId" '200')
        [void](Tester 'encaissement part patient 240' 'POST' "$fac/factures/$factureId/encaissement" '201' @{ montant = 240 })
        $b = Tester 'creer le bordereau' 'POST' "$fac/bordereaux" '201' @{ factureId = $factureId }
        [void](Tester 'bordereau en double' 'POST' "$fac/bordereaux" '409' @{ factureId = $factureId })
        if ($b.Json -and $b.Json.bordereauId) {
            [void](Tester 'correction du bordereau (v2)' 'PUT' "$fac/bordereaux/$($b.Json.bordereauId)/correction" '200' @{ actes = @(@{ codeActe = 'CHIR-A'; quantite = 1 }, @{ codeActe = 'NUIT'; quantite = 2 }) })
        }
    }
    $r = Tester 'facture IPG-0003 (4500 DT, a controler)' 'POST' "$fac/factures" '201' @{ ipg = 'IPG-0003'; sejourId = 'SEJ-0003'; dateSortie = $aujourdhui; numeroAssure = 'ST-300003'; organisme = 'STAR'; actes = @(@{ codeActe = 'CHIR-B'; quantite = 1 }, @{ codeActe = 'NUIT'; quantite = 5 }) }
    if ($r.Json -and $r.Json.factureId) {
        [void](Tester 'controle VALIDEE' 'PUT' "$fac/factures/$($r.Json.factureId)/controle" '200' @{ decision = 'VALIDEE'; commentaire = 'verifie par la finance' })
    }

    Titre '5c. Commandes (cycle complet d une commande fournisseur)'
    $r = Tester 'proposition PARA500' 'POST' "$com/commandes/proposition" '201' @{ codeArticle = 'PARA500'; stockActuel = 95; seuil = 100 }
    $cmd = if ($r.Json) { $r.Json.commandeId } else { $null }
    if ($cmd) {
        Write-Host "       commande : $cmd" -ForegroundColor DarkGray
        [void](Tester 'reception trop tot' 'POST' "$com/commandes/$cmd/reception" '409')
        [void](Tester 'statut VALIDEE' 'PUT' "$com/commandes/$cmd/statut" '200' @{ statut = 'VALIDEE' })
        [void](Tester 'statut ENVOYEE' 'PUT' "$com/commandes/$cmd/statut" '200' @{ statut = 'ENVOYEE' })
        [void](Tester 'recul de statut refuse' 'PUT' "$com/commandes/$cmd/statut" '409' @{ statut = 'PROPOSEE' })
        [void](Tester 'statut invalide' 'PUT' "$com/commandes/$cmd/statut" '400' @{ statut = 'BIDON' })
        [void](Tester 'reception' 'POST' "$com/commandes/$cmd/reception" '200')
        [void](Tester 'statut FACTUREE' 'PUT' "$com/commandes/$cmd/statut" '200' @{ statut = 'FACTUREE' })
        [void](Tester 'statut PAYEE' 'PUT' "$com/commandes/$cmd/statut" '200' @{ statut = 'PAYEE' })
        [void](Tester 'relire la commande' 'GET' "$com/commandes/$cmd" '200')
    }
}

# ------------------------------------------------------------------ 6. sejour complet
if ($Sejour) {
    Titre "6. Sejour complet pour $ipgTest (la sortie appelle l ESB Soins)"
    $lits = Appeler 'GET' "$sej/lits/libres"
    $lit = if ($lits.Json) { @($lits.Json)[0] } else { $null }
    if (-not $lit) {
        $script:ko++
        Write-Host '[KO] aucun lit libre : impossible d ouvrir un sejour' -ForegroundColor Red
    } else {
        Write-Host "       lit utilise : $($lit.litId) ($($lit.service))" -ForegroundColor DarkGray
        $r = Tester "ouvrir un sejour ($ipgTest, $($lit.litId))" 'POST' "$sej/sejours" '201' @{ ipg = $ipgTest; service = $lit.service; litId = $lit.litId }
        $sejourId = if ($r.Json) { $r.Json.sejourId } else { $null }
        if ($sejourId) {
            Write-Host "       sejour : $sejourId" -ForegroundColor DarkGray
            [void](Tester 'relire le sejour' 'GET' "$sej/sejours/$sejourId" '200')
            [void](Tester 'meme lit deja occupe' 'POST' "$sej/sejours" '409' @{ ipg = 'IPG-0002'; service = $lit.service; litId = $lit.litId })
            [void](Tester 'actes consultation + nuitees' 'POST' "$sej/sejours/$sejourId/actes" '201' @{ lignes = @(@{ codeActe = 'CONS'; quantite = 1; dateActe = $aujourdhui }, @{ codeActe = 'NUIT'; quantite = 2; dateActe = $aujourdhui }) })
            [void](Tester 'acte inconnu' 'POST' "$sej/sejours/$sejourId/actes" '400' @{ lignes = @(@{ codeActe = 'INCONNU'; quantite = 1; dateActe = $aujourdhui }) })
            [void](Tester 'actes : liste vide' 'POST' "$sej/sejours/$sejourId/actes" '400' @{ lignes = @() })
            [void](Tester 'lister les actes' 'GET' "$sej/sejours/$sejourId/actes" '200')
            $avant = Appeler 'GET' "$sto/stocks/AMOX1G"
            [void](Tester 'consommer 1 AMOX1G' 'POST' "$sto/consommations" '201' @{ sejourId = $sejourId; codeArticle = 'AMOX1G'; quantite = 1 })
            [void](Tester 'stock insuffisant' 'POST' "$sto/consommations" '409' @{ sejourId = $sejourId; codeArticle = 'AMOX1G'; quantite = 999999 })
            [void](Tester 'reception de 1 AMOX1G (remet le stock)' 'POST' "$sto/receptions" '201' @{ codeArticle = 'AMOX1G'; quantite = 1 })
            $apres = Appeler 'GET' "$sto/stocks/AMOX1G"
            Write-Host "       stock AMOX1G avant : $($avant.Texte)  apres : $($apres.Texte)" -ForegroundColor DarkGray
            [void](Tester 'consommations du sejour' 'GET' "$sto/consommations?sejourId=$sejourId" '200')
            $sortie = Tester 'valider la sortie' 'PUT' "$sej/sejours/$sejourId/sortie" '200'
            if ($sortie.Code -eq 200) {
                [void](Tester 'sortie en double' 'PUT' "$sej/sejours/$sejourId/sortie" '409')
                [void](Tester 'acte apres sortie' 'POST' "$sej/sejours/$sejourId/actes" '409' @{ lignes = @(@{ codeActe = 'CONS'; quantite = 1; dateActe = $aujourdhui }) })
            } else {
                Write-Host "       ATTENTION : la sortie a echoue (ESB Soins arrete ?). Le sejour $sejourId reste OUVERT et occupe le lit $($lit.litId)." -ForegroundColor Yellow
            }
        }
    }
}

# ------------------------------------------------------------------ resultat
Write-Host ''
$couleur = if ($script:ko -eq 0) { 'Green' } else { 'Red' }
Write-Host ("Resultat : {0} OK, {1} KO" -f $script:ok, $script:ko) -ForegroundColor $couleur
if ($script:ko -gt 0) { exit 1 }
