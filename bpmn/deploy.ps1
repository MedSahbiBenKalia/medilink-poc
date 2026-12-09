$ErrorActionPreference = 'Stop'
$config = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'config.psd1')

$files = @(
    'processus1-admission-facturation.bpmn',
    'accueil.form',
    'regularisation.form',
    'ouverture-sejour.form',
    'controle-facture.form',
    'correction-rejet.form',
    'encaissement.form'
)

$arguments = @(
    '--fail-with-body',
    '--silent',
    '--show-error',
    '--request', 'POST',
    '--form', 'deployment-name=medilink-processus1',
    '--form', 'deployment-source=Task8',
    '--form', 'enable-duplicate-filtering=true'
)

foreach ($file in $files) {
    $arguments += @('--form', "$file=@$(Join-Path $PSScriptRoot $file)")
}

$arguments += "$($config.CamundaRestUrl.TrimEnd('/'))/deployment/create"
$result = & curl.exe @arguments
if ($LASTEXITCODE -ne 0) {
    throw "Camunda deployment failed with curl exit code $LASTEXITCODE."
}

$result
