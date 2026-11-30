# Cree les groupes et comptes du processus 2 : pharmacie (pharma1), daf (daf1) et facturation (factu1) si absent.
# Meme principe que setup-users.ps1 (tache 8) ; mot de passe = identifiant (interfaces.md).
$ErrorActionPreference = 'Stop'
$config = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'config.psd1')
$baseUrl = $config.CamundaRestUrl.TrimEnd('/')

function Invoke-EngineRest {
    param(
        [Parameter(Mandatory = $true)][string]$Method,
        [Parameter(Mandatory = $true)][string]$Path,
        [object]$Body
    )
    $request = @{
        Method = $Method
        Uri = "$baseUrl$Path"
        ContentType = 'application/json'
    }
    if ($null -ne $Body) {
        $request.Body = ConvertTo-Json -InputObject $Body -Depth 8
    }
    try {
        Invoke-RestMethod @request
    }
    catch {
        throw "Camunda REST $Method $($request.Uri) failed: $($_.Exception.Message)"
    }
}

$groups = @(
    @{ Id = 'pharmacie'; Name = 'Pharmacie'; UserId = 'pharma1'; FirstName = 'Pharmacien'; LastName = 'Pharmacie' },
    @{ Id = 'daf'; Name = 'Direction financiere'; UserId = 'daf1'; FirstName = 'Directeur'; LastName = 'Financier' },
    @{ Id = 'facturation'; Name = 'Facturation'; UserId = 'factu1'; FirstName = 'Agent'; LastName = 'Facturation' }
)

foreach ($group in $groups) {
    $existingGroups = @(Invoke-EngineRest -Method Get -Path '/group')
    if (-not ($existingGroups | Where-Object { $_.id -eq $group.Id })) {
        Invoke-EngineRest -Method Post -Path '/group/create' -Body @{
            id = $group.Id
            name = $group.Name
            type = 'WORKFLOW'
        } | Out-Null
    }

    $existingUsers = @(Invoke-EngineRest -Method Get -Path '/user')
    if (-not ($existingUsers | Where-Object { $_.id -eq $group.UserId })) {
        Invoke-EngineRest -Method Post -Path '/user/create' -Body @{
            profile = @{
                id = $group.UserId
                firstName = $group.FirstName
                lastName = $group.LastName
                email = "$($group.UserId)@medilink.tn"
            }
            credentials = @{ password = $group.UserId }
        } | Out-Null
    }

    $userGroups = @(Invoke-EngineRest -Method Get -Path "/group?member=$($group.UserId)")
    if (-not ($userGroups | Where-Object { $_.id -eq $group.Id })) {
        Invoke-EngineRest -Method Put -Path "/group/$($group.Id)/members/$($group.UserId)" -Body $null | Out-Null
    }
}

'Created or verified groups: pharmacie, daf, facturation'
'Created or verified demo users: pharma1, daf1, factu1 (password equals username)'
