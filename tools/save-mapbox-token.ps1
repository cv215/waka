param([string]$PrivateRoot = (& (Join-Path $PSScriptRoot 'private-root.ps1')))
# Enregistre la cle publique Mapbox (elle commence par pk.) protegee par Windows (DPAPI, utilisateur courant).
# Elle sert a la carte des clients et, sur ce poste, aux itineraires du serveur. Collee ici, jamais affichee, jamais dans
# Git ni dans une conversation. Une cle secrete (sk.) est refusee : elle ne doit jamais arriver dans une page web.
$ErrorActionPreference = 'Stop'
$secrets = Join-Path $PrivateRoot 'Secrets'
$null = New-Item -ItemType Directory -Path $secrets -Force
Write-Host ''
Write-Host 'Cle Mapbox : ouvre https://account.mapbox.com puis copie "Default public token" (bouton a droite de la cle).'
while ($true) {
    $value = Read-Host -AsSecureString 'Colle la cle Mapbox (elle commence par pk.) puis Entree'
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($value)
    try { $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
    $plain = $plain.Trim()
    $length = $plain.Length
    $secret = $plain -clike 'sk.*'
    $ok = $plain -cmatch '^pk\.[0-9A-Za-z_-]{20,400}\.[0-9A-Za-z_-]{10,200}$'
    if ($ok) { ConvertTo-SecureString $plain -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath (Join-Path $secrets 'WAKA_MAPBOX_PUBLIC_TOKEN.dpapi') }
    $plain = $null
    if ($length -eq 0) { Write-Host '  Rien n a ete colle. Copie la cle puis recommence (clic droit ou Ctrl+V).'; continue }
    if ($secret) { Write-Host '  Refuse : c est une cle secrete (sk.). Prends la cle publique, qui commence par pk.'; continue }
    if (-not $ok) { Write-Host ('  Refuse : ' + $length + ' caracteres. Une cle publique Mapbox commence par pk. et contient deux points.'); continue }
    Write-Host '  OK. La carte Mapbox de l apercu peut s en servir.'
    break
}
