param([string]$PrivateRoot = (& (Join-Path $PSScriptRoot 'private-root.ps1')))
# Enregistre la cle Google de la carte pour la VERSION WEB (ouimoon.com), protegee par Windows (DPAPI, utilisateur courant).
# Google n'accepte qu'un type de restriction par cle : la cle "carte" de l'application Android est limitee a l'application,
# celle-ci est limitee au site (https://ouimoon.com/*). Collee ici, jamais affichee, jamais dans Git ni dans une conversation.
# Sans cette cle, la version web utilise la cle carte de l'application (tools/save-google-maps-keys.ps1).
$ErrorActionPreference = 'Stop'
$secrets = Join-Path $PrivateRoot 'Secrets'
$null = New-Item -ItemType Directory -Path $secrets -Force
while ($true) {
    $value = Read-Host -AsSecureString 'Colle la cle Google "Nouveau Ouimoon carte web" (limitee au site ouimoon.com)'
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($value)
    try { $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
    $plain = $plain.Trim()
    $length = $plain.Length
    $ok = $plain -cmatch '^AIza[0-9A-Za-z_-]{35}$'
    if ($ok) { ConvertTo-SecureString $plain -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath (Join-Path $secrets 'WAKA_GOOGLE_WEB_MAP_KEY.dpapi') }
    $plain = $null
    if ($length -eq 0) { Write-Host '  Rien n a ete colle. Copie la cle dans Google Cloud puis recommence (clic droit ou Ctrl+V).'; continue }
    if (-not $ok) { Write-Host ('  Refuse : ' + $length + ' caracteres. Une cle Google commence par AIza et fait 39 caracteres.'); continue }
    Write-Host '  OK (39 caracteres). Elle sera utilisee a la prochaine construction (tools\build-release.ps1).'
    break
}
