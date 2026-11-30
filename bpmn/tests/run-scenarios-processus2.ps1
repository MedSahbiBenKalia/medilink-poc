# Joue les scenarios du processus 2 sur Camunda avec les faux services (node tests/mock_processus2.js).
# Meme principe que run-scenarios.ps1 (tache 8) : demarre l'instance, realise les taches humaines par l'API REST,
# puis verifie le chemin parcouru dans l'historique. Prerequis : Camunda lance, deploy-processus2.ps1 et
# setup-users-processus2.ps1 executes, mock lance. Usage (depuis bpmn/) : .\tests\run-scenarios-processus2.ps1
$ErrorActionPreference = 'Stop'
$config = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot '..\config.psd1')
$config2 = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot '..\config-processus2.psd1')
$engine = $config.CamundaRestUrl.TrimEnd('/')
$mock = $config2.MockServiceBaseUrl.TrimEnd('/')

function Invoke-Camunda {
    param(
        [Parameter(Mandatory = $true)][string]$Method,
        [Parameter(Mandatory = $true)][string]$Path,
        [object]$Body
    )
    $request = @{ Method = $Method; Uri = "$engine$Path"; TimeoutSec = 20 }
    if ($null -ne $Body) {
        $request.ContentType = 'application/json'
        $request.Body = ConvertTo-Json -InputObject $Body -Depth 20
    }
    Invoke-RestMethod @request
}

function Get-CamundaCollection {
    param([Parameter(Mandatory = $true)][string]$Path)
    $result = Invoke-Camunda -Method Get -Path $Path
    if ($null -ne $result) { @($result) }
}

function Wait-Task {
    param([string]$ProcessInstanceId, [string]$TaskDefinitionKey, [int]$TimeoutSeconds = 40)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $task = @(Get-CamundaCollection -Path "/task?processInstanceId=$ProcessInstanceId") |
            Where-Object { $_.taskDefinitionKey -eq $TaskDefinitionKey } | Select-Object -First 1
        if ($null -ne $task) { return $task }
        $incidents = @(Get-CamundaCollection -Path "/incident?processInstanceId=$ProcessInstanceId")
        if ($incidents.Count -gt 0) {
            throw "Incident Camunda sur $ProcessInstanceId a $($incidents[0].activityId) : $($incidents[0].incidentMessage)"
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "Delai depasse : tache '$TaskDefinitionKey' absente sur $ProcessInstanceId."
}

function Wait-End {
    param([string]$ProcessInstanceId, [int]$TimeoutSeconds = 40)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $history = Invoke-Camunda -Method Get -Path "/history/process-instance/$ProcessInstanceId"
        if ($null -ne $history.endTime) { return }
        $incidents = @(Get-CamundaCollection -Path "/incident?processInstanceId=$ProcessInstanceId")
        if ($incidents.Count -gt 0) {
            throw "Incident Camunda sur $ProcessInstanceId a $($incidents[0].activityId) : $($incidents[0].incidentMessage)"
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "Delai depasse : le processus $ProcessInstanceId n'est pas termine."
}

function Complete-Task {
    param([object]$Task, [hashtable]$Variables = @{})
    Invoke-Camunda -Method Post -Path "/task/$($Task.id)/complete" -Body @{ variables = $Variables } | Out-Null
}

function New-Var { param($Value, [string]$Type = 'String') @{ value = $Value; type = $Type } }

function Start-Scenario {
    param([hashtable]$S)
    $variables = @{
        codeArticle = New-Var $S.Article
        libelle = New-Var 'Article de test'
        stockActuel = New-Var 95 'Integer'
        seuil = New-Var 100 'Integer'
        commandesUrl = New-Var $mock
        stockUrl = New-Var $mock
        esbGestionUrl = New-Var "$mock/esb-gestion"
    }
    $result = Invoke-Camunda -Method Post -Path '/process-definition/key/processus2-reapprovisionnement/start' -Body @{ variables = $variables }
    $id = $result.id

    Complete-Task (Wait-Task $id 'T_ValiderCommande') @{ decisionPharmacien = New-Var $S.Pharmacien }
    if ($S.Pharmacien -eq 'VALIDEE') {
        if ($S.Daf) {
            Complete-Task (Wait-Task $id 'T_ValiderDepense') @{ decisionDaf = New-Var $S.Daf }
        }
        if (-not $S.Daf -or $S.Daf -eq 'VALIDEE') {
            Complete-Task (Wait-Task $id 'T_Receptionner') @{
                quantiteRecue = New-Var $S.QuantiteRecue 'Long'
                montantFacture = New-Var ([double]$S.MontantFacture) 'Double'
            }
            if ($S.Ecart) {
                Complete-Task (Wait-Task $id 'T_TraiterEcart') @{ commentaireEcart = New-Var 'Fournisseur contacte, reliquat a venir' }
            }
            Complete-Task (Wait-Task $id 'T_Payer') @{ referencePaiement = New-Var 'VIR-TEST-0001' }
        }
    }
    Wait-End $id

    $activities = @(Get-CamundaCollection -Path "/history/activity-instance?processInstanceId=$id")
    $ids = @($activities | ForEach-Object { $_.activityId })
    $missing = @($S.Attendues | Where-Object { $ids -notcontains $_ })
    if ($missing.Count -gt 0) { throw "Scenario '$($S.Nom)' : etapes manquantes : $($missing -join ', ')." }
    $forbidden = @($S.Interdites | Where-Object { $ids -contains $_ })
    if ($forbidden.Count -gt 0) { throw "Scenario '$($S.Nom)' : etapes qui ne devaient pas avoir lieu : $($forbidden -join ', ')." }
    $montant = @(Get-CamundaCollection -Path "/history/variable-instance?processInstanceId=$id&variableName=montant")
    if ($montant.Count -eq 0 -or [double]$montant[0].value -ne [double]$S.Montant) {
        throw "Scenario '$($S.Nom)' : montant attendu $($S.Montant) DT."
    }
    "OK  $($S.Nom) (instance $id, $($S.Montant) DT)"
}

$chemin = @('T_Proposer', 'T_ValiderCommande', 'T_Validee', 'T_Envoyer', 'T_Envoyee', 'T_Receptionner', 'T_RecepStock', 'T_Livree', 'T_Sage', 'T_Facturee', 'T_Payer', 'T_Payee', 'E_Paye')
$scenarios = @(
    @{ Nom = 'S1 nominal (PARA500, 1000 DT)'; Article = 'PARA500'; Pharmacien = 'VALIDEE'; Daf = $null; QuantiteRecue = 500; MontantFacture = 1000; Ecart = $false; Montant = 1000
       Attendues = $chemin; Interdites = @('T_ValiderDepense', 'T_TraiterEcart') },
    @{ Nom = 'S2 depense superieure a 2000 DT validee par le DAF (CHER, 3000 DT)'; Article = 'CHER'; Pharmacien = 'VALIDEE'; Daf = 'VALIDEE'; QuantiteRecue = 300; MontantFacture = 3000; Ecart = $false; Montant = 3000
       Attendues = $chemin + @('T_ValiderDepense'); Interdites = @('T_TraiterEcart') },
    @{ Nom = 'S3 ecart de livraison (480 recus au lieu de 500)'; Article = 'PARA500'; Pharmacien = 'VALIDEE'; Daf = $null; QuantiteRecue = 480; MontantFacture = 1000; Ecart = $true; Montant = 1000
       Attendues = $chemin + @('T_TraiterEcart'); Interdites = @('T_ValiderDepense') },
    @{ Nom = 'S4 refus du pharmacien'; Article = 'PARA500'; Pharmacien = 'REFUSEE'; Daf = $null; Montant = 1000
       Attendues = @('T_Proposer', 'T_ValiderCommande', 'E_Annulee1'); Interdites = @('T_Envoyer', 'T_Sage') },
    @{ Nom = 'S5 refus du DAF (CHER, 3000 DT)'; Article = 'CHER'; Pharmacien = 'VALIDEE'; Daf = 'REFUSEE'; Montant = 3000
       Attendues = @('T_ValiderDepense', 'E_Annulee2'); Interdites = @('T_Envoyer', 'T_Sage') }
)

foreach ($scenario in $scenarios) {
    Start-Scenario -S $scenario
}
'Tous les scenarios du processus 2 sont OK.'
