param([string]$PrivateRoot = (& (Join-Path $PSScriptRoot 'private-root.ps1')))
# Enregistre sur ce poste, protege par Windows (DPAPI, utilisateur courant), ce qu'il faut pour envoyer les codes par
# e-mail avec Cloudflare Email Service (K41) :
#   - le jeton d'API Cloudflare (permission "Email Sending: Edit") : tape ici, jamais affiche, jamais ecrit en clair ;
#   - l'identifiant du compte Cloudflare (32 caracteres, pas un secret) ;
#   - l'adresse e-mail du fondateur, la seule qui puisse ouvrir l'administration (privee : jamais dans Git).
# Ensuite : tools\envoyer-cles-serveur.ps1 -Server ubuntu@149.202.45.176
$ErrorActionPreference = 'Stop'
$secrets = Join-Path $PrivateRoot 'Secrets'
$null = New-Item -ItemType Directory -Path $secrets -Force
while ($true) {
    $value = Read-Host -AsSecureString 'Colle le jeton d API Cloudflare (Email Sending) puis Entree (rien ne s affiche, c est normal)'
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($value)
    try { $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
    $plain = $plain.Trim()
    $ok = $plain -cmatch '^[A-Za-z0-9_.-]{20,200}$'
    $length = $plain.Length
    $plain = $null
    if ($length -eq 0) { Write-Host '  Rien n a ete colle. Copie le jeton dans Cloudflare puis recommence.'; continue }
    if (-not $ok) { Write-Host ('  Refuse : ' + $length + ' caracteres, ce n est pas un jeton Cloudflare. Recopie-le sans espace.'); continue }
    $value | ConvertFrom-SecureString | Set-Content -LiteralPath (Join-Path $secrets 'WAKA_CLOUDFLARE_EMAIL_TOKEN.dpapi')
    Write-Host ('  Jeton enregistre (' + $length + ' caracteres).')
    break
}
while ($true) {
    $account = (Read-Host 'Identifiant du compte Cloudflare (Account ID, 32 caracteres, a droite de la page d accueil du compte)').Trim().ToLowerInvariant()
    if ($account -cmatch '^[0-9a-f]{32}$') { break }
    Write-Host '  Refuse : 32 caracteres, chiffres et lettres de a a f.'
}
ConvertTo-SecureString $account -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath (Join-Path $secrets 'WAKA_CLOUDFLARE_ACCOUNT_ID.dpapi')
Write-Host '  Identifiant du compte enregistre.'
while ($true) {
    $email = (Read-Host 'Ton adresse e-mail, la seule qui pourra ouvrir l administration').Trim().ToLowerInvariant()
    if ($email -cmatch '^[a-z0-9._%+-]{1,64}@[a-z0-9.-]{1,190}\.[a-z]{2,24}$') { break }
    Write-Host '  Refuse : une adresse comme prenom.nom@gmail.com.'
}
ConvertTo-SecureString $email -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath (Join-Path $secrets 'WAKA_FOUNDER_EMAIL.dpapi')
$email = $null
Write-Host 'Enregistre sur ce poste. Pour les envoyer au serveur : tools\envoyer-cles-serveur.ps1 -Server ubuntu@149.202.45.176'
