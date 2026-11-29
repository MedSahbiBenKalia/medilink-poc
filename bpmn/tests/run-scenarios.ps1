$ErrorActionPreference = 'Stop'
$config = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot '..\config.psd1')
$engine = $config.CamundaRestUrl.TrimEnd('/')
$mock = $config.MockServiceBaseUrl.TrimEnd('/')

function Invoke-Camunda {
    param(
        [Parameter(Mandatory = $true)][string]$Method,
        [Parameter(Mandatory = $true)][string]$Path,
        [object]$Body
    )

    $request = @{
        Method = $Method
        Uri = "$engine$Path"
        TimeoutSec = 20
    }
    if ($null -ne $Body) {
        $request.ContentType = 'application/json'
        $request.Body = ConvertTo-Json -InputObject $Body -Depth 20
    }
    Invoke-RestMethod @request
}

function Get-Tasks {
    param([string]$ProcessInstanceId)
    @(Get-CamundaCollection -Path "/task?processInstanceId=$ProcessInstanceId")
}

function Get-CamundaCollection {
    param([Parameter(Mandatory = $true)][string]$Path)
    $result = Invoke-Camunda -Method Get -Path $Path
    if ($null -ne $result) {
        @($result)
    }
}

function Wait-Task {
    param(
        [string]$ProcessInstanceId,
        [string]$TaskDefinitionKey,
        [int]$TimeoutSeconds = 30
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $task = Get-Tasks -ProcessInstanceId $ProcessInstanceId |
            Where-Object { $_.taskDefinitionKey -eq $TaskDefinitionKey } |
            Select-Object -First 1
        if ($null -ne $task) {
            return $task
        }
        $incidents = @(Get-CamundaCollection -Path "/incident?processInstanceId=$ProcessInstanceId")
        if ($incidents.Count -gt 0) {
            throw "Camunda incident on process $ProcessInstanceId at $($incidents[0].activityId): $($incidents[0].incidentMessage)"
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)

    throw "Timed out waiting for task '$TaskDefinitionKey' on process $ProcessInstanceId."
}

function Wait-Activity {
    param(
        [string]$ProcessInstanceId,
        [string]$ActivityId,
        [int]$TimeoutSeconds = 30
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $subscriptions = @(Get-CamundaCollection -Path "/event-subscription?processInstanceId=$ProcessInstanceId&eventType=message")
        if ($subscriptions | Where-Object { $_.activityId -eq $ActivityId }) {
            return
        }
        $incidents = @(Get-CamundaCollection -Path "/incident?processInstanceId=$ProcessInstanceId")
        if ($incidents.Count -gt 0) {
            throw "Camunda incident on process $ProcessInstanceId at $($incidents[0].activityId): $($incidents[0].incidentMessage)"
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)

    throw "Timed out waiting for activity '$ActivityId' on process $ProcessInstanceId."
}

function Complete-Task {
    param([object]$Task, [hashtable]$Variables = @{})
    Invoke-Camunda -Method Post -Path "/task/$($Task.id)/complete" -Body @{ variables = $Variables } | Out-Null
}

function Get-ProcessVariable {
    param([string]$ProcessInstanceId, [string]$Name)
    Invoke-Camunda -Method Get -Path "/process-instance/$ProcessInstanceId/variables/$Name"
}

function Assert-ScenarioResult {
    param(
        [hashtable]$Scenario,
        [string]$ProcessInstanceId
    )

    $history = Invoke-Camunda -Method Get -Path "/history/process-instance/$ProcessInstanceId"
    if ($null -eq $history.endTime) {
        throw "Process $ProcessInstanceId has no end time after scenario '$($Scenario.Name)'."
    }

    $activities = @(Get-CamundaCollection -Path "/history/activity-instance?processInstanceId=$ProcessInstanceId")
    $activityIds = @($activities | ForEach-Object { $_.activityId })
    $missingActivities = @($Scenario.ExpectedActivities | Where-Object { $activityIds -notcontains $_ })
    if ($missingActivities.Count -gt 0) {
        throw "Scenario '$($Scenario.Name)' missed activities: $($missingActivities -join ', ')."
    }

    $amounts = @(Get-CamundaCollection -Path "/history/variable-instance?processInstanceId=$ProcessInstanceId&variableName=montantTotal")
    if ($amounts.Count -eq 0 -or [double]$amounts[0].value -ne [double]$Scenario.ExpectedAmount) {
        $actualAmount = if ($amounts.Count -gt 0) { $amounts[0].value } else { 'missing' }
        throw "Scenario '$($Scenario.Name)' expected $($Scenario.ExpectedAmount) DT, got $actualAmount."
    }
}

function Send-Message {
    param([hashtable]$Body)
    Invoke-Camunda -Method Post -Path '/message' -Body $Body | Out-Null
}

function Start-Scenario {
    param(
        [string]$Ipg,
        [string]$NumeroAssure,
        [string]$TypeCouverture,
        [string]$Assureur,
        [string]$Organisme
    )

    $variables = @{
        ipg = @{ value = $Ipg; type = 'String' }
        numeroAssure = @{ value = $NumeroAssure; type = 'String' }
        typeCouverture = @{ value = $TypeCouverture; type = 'String' }
        assureur = @{ value = $Assureur; type = 'String' }
        organisme = @{ value = $Organisme; type = 'String' }
        esbSoinsUrl = @{ value = "$mock/esb-soins"; type = 'String' }
        couvertureUrl = @{ value = "$mock/couvertures"; type = 'String' }
        sejourUrl = @{ value = $mock; type = 'String' }
        esbGestionUrl = @{ value = "$mock/esb-gestion"; type = 'String' }
    }
    $result = Invoke-Camunda -Method Post -Path '/process-definition/key/processus1-admission-facturation/start' -Body @{
        variables = $variables
        businessKey = $Ipg
    }
    $result.id
}

function Complete-Admission {
    param([string]$ProcessInstanceId)
    $task = Wait-Task -ProcessInstanceId $ProcessInstanceId -TaskDefinitionKey 'OuvrirSejour'
    Complete-Task -Task $task -Variables @{
        serviceSejour = @{ value = 'CHIRURGIE'; type = 'String' }
        litId = @{ value = 'L-12'; type = 'String' }
    }
    Wait-Activity -ProcessInstanceId $ProcessInstanceId -ActivityId 'AttenteSortie'
}

function Send-Discharge {
    param([string]$ProcessInstanceId, [string]$Ipg, [array]$Actes)
    Send-Message -Body @{
        messageName = 'sortieValidee'
        correlationKeys = @{ ipg = @{ value = $Ipg; type = 'String' } }
        processVariables = @{
            dateSortie = @{ value = '2026-12-12'; type = 'String' }
            actes = @{
                value = ConvertTo-Json -InputObject $Actes -Depth 20 -Compress
                type = 'Json'
                valueInfo = @{ serializationDataFormat = 'application/json' }
            }
        }
    }
}

function Send-CnamDecision {
    param([string]$BordereauId, [string]$Decision, [string]$Reason)
    Send-Message -Body @{
        messageName = 'reponseCnam'
        correlationKeys = @{ bordereauId = @{ value = $BordereauId; type = 'String' } }
        processVariables = @{
            decisionCnam = @{ value = $Decision; type = 'String' }
            motifRejet = @{ value = $Reason; type = 'String' }
        }
    }
}

function Finish-Payment {
    param([string]$ProcessInstanceId)
    $task = Wait-Task -ProcessInstanceId $ProcessInstanceId -TaskDefinitionKey 'Encaisser'
    $partPatient = (Get-ProcessVariable -ProcessInstanceId $ProcessInstanceId -Name 'partPatient').value
    Complete-Task -Task $task -Variables @{
        montantEncaisse = @{ value = $partPatient; type = 'Double' }
        moyenPaiement = @{ value = 'ESPECES'; type = 'String' }
    }
    $deadline = (Get-Date).AddSeconds(30)
    do {
        $history = Invoke-Camunda -Method Get -Path "/history/process-instance/$ProcessInstanceId"
        if ($history.endTime) {
            return
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "Process $ProcessInstanceId did not finish after payment."
}

$baseActes = @(
    @{ codeActe = 'CHIR-A'; quantite = 1; prixUnitaire = 800 }
    @{ codeActe = 'NUIT'; quantite = 2; prixUnitaire = 200 }
)
$scenarios = @(
    @{ Name = 'nominal'; Ipg = 'IPG-0001'; NumeroAssure = 'CN-100001'; Type = 'CNAM'; Assureur = $null; Organisme = 'CNAM'; Actes = $baseActes; Reject = $false; Regularize = $false; Control = $false; ExpectedAmount = 1200; ExpectedActivities = @('EndPaiement') }
    @{ Name = 'droits-invalides'; Ipg = 'IPG-0002'; NumeroAssure = 'CN-100002'; Type = 'CNAM'; Assureur = $null; Organisme = 'CNAM'; Actes = $baseActes; Reject = $false; Regularize = $true; Control = $false; ExpectedAmount = 1200; ExpectedActivities = @('RegulariserDroits', 'EndPaiement') }
    @{ Name = 'facture-a-controler'; Ipg = 'IPG-0003'; NumeroAssure = 'ST-300003'; Type = 'ASSUREUR'; Assureur = 'STAR'; Organisme = 'STAR'; Actes = @(
        @{ codeActe = 'CHIR-B'; quantite = 1; prixUnitaire = 3500 }
        @{ codeActe = 'NUIT'; quantite = 5; prixUnitaire = 200 }
    ); Reject = $false; Regularize = $false; Control = $true; ExpectedAmount = 4500; ExpectedActivities = @('ControlerFacture', 'EndPaiement') }
    @{ Name = 'rejet-cnam'; Ipg = 'IPG-0004'; NumeroAssure = 'CN-100004'; Type = 'CNAM'; Assureur = $null; Organisme = 'CNAM'; Actes = @(
        @{ codeActe = 'CONS'; quantite = 1; prixUnitaire = 50 }
        @{ codeActe = 'RADIO'; quantite = 1; prixUnitaire = 120 }
    ); Reject = $true; Regularize = $false; Control = $false; ExpectedAmount = 170; ExpectedActivities = @('CorrigerBordereau', 'AttenteReponseCorrigee', 'EndPaiement') }
)

$results = @()
foreach ($scenario in $scenarios) {
    Write-Output "Running scenario: $($scenario.Name)"
    $resetBody = ConvertTo-Json -InputObject @{ ipg = $scenario.Ipg } -Compress
    Invoke-RestMethod -Method Post -Uri "$mock/__test/reset" -ContentType 'application/json' `
        -Body $resetBody -TimeoutSec 20 | Out-Null
    $processId = Start-Scenario -Ipg $scenario.Ipg -NumeroAssure $scenario.NumeroAssure `
        -TypeCouverture $scenario.Type -Assureur $scenario.Assureur -Organisme $scenario.Organisme

    if ($scenario.Regularize) {
        $task = Wait-Task -ProcessInstanceId $processId -TaskDefinitionKey 'RegulariserDroits'
        Complete-Task -Task $task -Variables @{
            droitsRegularises = @{ value = $true; type = 'Boolean' }
            accordId = @{ value = 'ACC-REGULARISE'; type = 'String' }
        }
    }

    Complete-Admission -ProcessInstanceId $processId
    Send-Discharge -ProcessInstanceId $processId -Ipg $scenario.Ipg -Actes $scenario.Actes

    if ($scenario.Control) {
        $task = Wait-Task -ProcessInstanceId $processId -TaskDefinitionKey 'ControlerFacture'
        Complete-Task -Task $task -Variables @{
            decisionControle = @{ value = 'VALIDEE'; type = 'String' }
            motifControle = @{ value = 'Controle valide'; type = 'String' }
        }
    }

    Wait-Activity -ProcessInstanceId $processId -ActivityId 'AttenteReponseCnam'
    $bordereauId = (Get-ProcessVariable -ProcessInstanceId $processId -Name 'bordereauId').value

    if ($scenario.Reject) {
        Send-CnamDecision -BordereauId $bordereauId -Decision 'REJETE' -Reason 'Code acte a corriger'
        $task = Wait-Task -ProcessInstanceId $processId -TaskDefinitionKey 'CorrigerRejet'
        Complete-Task -Task $task -Variables @{
            motifCorrection = @{ value = 'Correction du code acte'; type = 'String' }
        }
        Wait-Activity -ProcessInstanceId $processId -ActivityId 'AttenteReponseCorrigee'
        Send-CnamDecision -BordereauId $bordereauId -Decision 'ACCEPTE' -Reason $null
    }
    else {
        Send-CnamDecision -BordereauId $bordereauId -Decision 'ACCEPTE' -Reason $null
    }

    Finish-Payment -ProcessInstanceId $processId
    Assert-ScenarioResult -Scenario $scenario -ProcessInstanceId $processId
    $results += [pscustomobject]@{
        Scenario = $scenario.Name
        ProcessInstanceId = $processId
        BordereauId = $bordereauId
        Amount = $scenario.ExpectedAmount
        Result = 'COMPLETED'
    }
    Write-Output "Passed: $($scenario.Name) ($processId)"
}

$results | Format-Table -AutoSize
