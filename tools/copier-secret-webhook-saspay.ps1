param([string]$PrivateRoot = (& (Join-Path $PSScriptRoot 'private-root.ps1')))
# Remet le secret du webhook SasPay de ce poste dans le presse-papiers, pour le coller dans SasPay, puis vide le
# presse-papiers quand on appuie sur Entree. Le secret n'est jamais affiche.
$ErrorActionPreference = 'Stop'
$file = Join-Path $PrivateRoot 'Secrets\WAKA_SASPAY_WEBHOOK_SECRET.dpapi'
if (-not (Test-Path -LiteralPath $file)) { throw 'Aucun secret sur ce poste : lancer d abord tools\generer-secret-webhook-saspay.ps1.' }
$pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Get-Content -LiteralPath $file | ConvertTo-SecureString))
try { Set-Clipboard -Value ([Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
Write-Host 'Secret copie dans le presse-papiers. Colle-le dans le champ "Secret de signature" de SasPay (clic droit, Coller, ou Ctrl+V).'
$null = Read-Host 'Appuie sur Entree une fois colle, pour vider le presse-papiers'
Set-Clipboard -Value ' '
Write-Host 'Presse-papiers vide.'
