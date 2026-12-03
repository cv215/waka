param([string]$PrivateRoot = (& (Join-Path $PSScriptRoot 'private-root.ps1')))
# Cree le secret de signature du webhook SasPay sur ce poste, au lieu de le laisser generer par SasPay : SasPay verifie
# l'adresse du webhook des sa creation, et le serveur Ouimoon ne repond qu'aux messages signes avec un secret qu'il
# connait deja. Le secret est enregistre protege par Windows (DPAPI), jamais affiche. Pour le coller dans SasPay a la
# fin : tools\copier-secret-webhook-saspay.ps1.
$ErrorActionPreference = 'Stop'
$secrets = Join-Path $PrivateRoot 'Secrets'
$null = New-Item -ItemType Directory -Path $secrets -Force
$file = Join-Path $secrets 'WAKA_SASPAY_WEBHOOK_SECRET.dpapi'
if (Test-Path -LiteralPath $file) {
    $answer = Read-Host 'Un secret de webhook existe deja sur ce poste. Le remplacer ? (oui / non)'
    if ($answer -ne 'oui') { Write-Host 'Rien n a change.'; exit 0 }
}
$bytes = New-Object byte[] 32
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$secret = 'whsec_' + ([Convert]::ToBase64String($bytes) -replace '\+', '-' -replace '/', '_' -replace '=', '')
[Array]::Clear($bytes, 0, $bytes.Length)
ConvertTo-SecureString $secret -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $file
Write-Host ('Secret cree (' + $secret.Length + ' caracteres) et enregistre sur ce poste.')
$secret = $null
Write-Host 'Il sera envoye au serveur avec les autres cles, puis colle dans SasPay a la fin (tools\copier-secret-webhook-saspay.ps1).'
