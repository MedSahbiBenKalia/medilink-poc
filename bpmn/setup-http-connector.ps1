param(
    [Parameter(Mandatory = $true)]
    [string]$CamundaRunPath
)

$ErrorActionPreference = 'Stop'
$CamundaRunPath = (Resolve-Path -Path $CamundaRunPath).Path
$userlib = Join-Path $CamundaRunPath 'configuration\userlib'
if (-not (Test-Path -Path $userlib -PathType Container)) {
    New-Item -Path $userlib -ItemType Directory -Force | Out-Null
}

$artifacts = @(
    @{ Group = 'org/camunda/connect'; Name = 'camunda-connect-core'; Version = '7.24.0' }
    @{ Group = 'org/camunda/connect'; Name = 'camunda-connect-http-client'; Version = '7.24.0' }
    @{ Group = 'org/apache/httpcomponents/client5'; Name = 'httpclient5'; Version = '5.4.3' }
    @{ Group = 'org/apache/httpcomponents/core5'; Name = 'httpcore5'; Version = '5.3.4' }
    @{ Group = 'org/apache/httpcomponents/core5'; Name = 'httpcore5-h2'; Version = '5.3.4' }
)

foreach ($artifact in $artifacts) {
    $fileName = "$($artifact.Name)-$($artifact.Version).jar"
    $destination = Join-Path $userlib $fileName
    if (Test-Path -Path $destination -PathType Leaf) {
        continue
    }

    $url = "https://repo.maven.apache.org/maven2/$($artifact.Group)/$($artifact.Name)/$($artifact.Version)/$fileName"
    Invoke-WebRequest -Uri $url -OutFile $destination -UseBasicParsing
    if ((Get-Item -Path $destination).Length -eq 0) {
        throw "Downloaded connector dependency is empty: $url"
    }
}

Write-Output "Installed Camunda Connect HTTP connector dependencies to $userlib. Restart Camunda Run before deploying the process."
