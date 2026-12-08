# Deploie le processus 2 (BPMN + 6 formulaires) sur Camunda. Meme principe que deploy.ps1 (tache 8).
# L'URL de Camunda vient de config.psd1 (CamundaRestUrl).
$ErrorActionPreference = 'Stop'
$config = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'config.psd1')

$files = @(
    'processus2-reapprovisionnement.bpmn',
    'reappro-demarrage.form',
    'reappro-validation-commande.form',
    'reappro-validation-depense.form',
    'reappro-reception.form',
    'reappro-ecart.form',
    'reappro-paiement.form'
)

$arguments = @(
    '--fail-with-body',
    '--silent',
    '--show-error',
    '--request', 'POST',
    '--form', 'deployment-name=medilink-processus2',
    '--form', 'deployment-source=Task9',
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
