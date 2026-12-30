param(
    # Le compte et l'adresse du serveur, par exemple ubuntu@149.202.45.176.
    [Parameter(Mandatory = $true)][string]$Server,
    [string]$PrivateRoot,
    # La copie de demonstration seulement : elle recoit le jeton Mapbox, jamais les cles de paiement, de SMS ou d'e-mail.
    [switch]$Demo
)
# Windows PowerShell 5.1 (-File, parametre obligatoire) : $PSScriptRoot est vide dans les valeurs par defaut de param.
if (-not $PrivateRoot) { $PrivateRoot = & (Join-Path $PSScriptRoot 'private-root.ps1') }
# Envoie au serveur les cles deja enregistrees sur ce poste (Cooms, Google serveur, SasPay reel si presente, identifiant
# de connexion avec Google), sans les
# retaper : lues depuis la protection Windows, transmises par la connexion SSH chiffree sur l'entree standard, jamais
# affichees, jamais en argument d'une commande, jamais dans Git ni dans une conversation.
# Une cle SasPay de bac a sable (sk_test_) n'est jamais envoyee au serveur de production.
$ErrorActionPreference = 'Stop'
if ($Server -notmatch '^[a-z_][a-z0-9_-]{0,31}@[A-Za-z0-9.:-]{3,253}$') { throw 'Serveur attendu sous la forme compte@adresse.' }
$secrets = Join-Path $PrivateRoot 'Secrets'
$checks = [ordered]@{
    'WAKA_COOMS_KEY'             = '^coom_[a-z]+_[A-Za-z0-9]{16,200}$'
    'WAKA_COOMS_URL'             = '^https://[a-z0-9-]+\.cooms\.app$'
    'WAKA_GOOGLE_SERVER_KEY'     = '^AIza[0-9A-Za-z_-]{35}$'
    'WAKA_SASPAY_KEY'            = '^sk_live_[!-~]{8,300}$'
    'WAKA_SASPAY_WEBHOOK_SECRET' = '^[!-~]{8,300}$'
    'WAKA_SASPAY_EMAIL'          = '^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,190}\.[A-Za-z]{2,24}$'
    # Connexion avec Google : identifiant(s) client OAuth de Ouimoon, separes par des virgules (pas un secret).
    'WAKA_GOOGLE_OAUTH_CLIENT_IDS' = '^[0-9]{6,20}-[a-z0-9]{10,64}\.apps\.googleusercontent\.com(,[0-9]{6,20}-[a-z0-9]{10,64}\.apps\.googleusercontent\.com){0,4}$'
    # Codes par e-mail (K41) : Cloudflare Email Service, et la seule adresse qui peut ouvrir l'administration.
    'WAKA_CLOUDFLARE_EMAIL_TOKEN' = '^[A-Za-z0-9_.-]{20,200}$'
    'WAKA_CLOUDFLARE_ACCOUNT_ID'  = '^[0-9a-f]{32}$'
    'WAKA_FOUNDER_EMAIL'          = '^[a-z0-9._%+-]{1,64}@[a-z0-9.-]{1,190}\.[a-z]{2,24}$'
    # Boite assistance@ouimoon.com (13 decembre 2026) : le secret partage avec le Worker de reception des e-mails
    # (cree par tools\installer-worker-assistance.ps1).
    'WAKA_SUPPORT_MAIL_SECRET'    = '^[A-Za-z0-9_-]{43}$'
    # Notifications sur les telephones (K45) : le compte de service Firebase, son fichier JSON en Base64
    # (enregistre par tools\save-firebase-keys.ps1).
    'WAKA_FCM_SERVICE_ACCOUNT'    = '^[A-Za-z0-9+/]{100,16000}={0,2}$'
    # Trajets et recherche de lieux des clients avec la carte Mapbox (16 decembre 2026) : le jeton du serveur.
    'WAKA_MAPBOX_PUBLIC_TOKEN'    = '^pk\.[0-9A-Za-z_-]{20,400}\.[0-9A-Za-z_-]{10,200}$'
}
# Sans le jeton du site, les clients gardent la carte Google : le serveur garde alors aussi ses trajets Google.
if (-not (Test-Path -LiteralPath (Join-Path $secrets 'WAKA_MAPBOX_WEB_TOKEN.dpapi'))) { $checks.Remove('WAKA_MAPBOX_PUBLIC_TOKEN') }
if ($Demo) { foreach ($name in @($checks.Keys)) { if ($name -ne 'WAKA_MAPBOX_PUBLIC_TOKEN') { $checks.Remove($name) } } }
$lines = New-Object System.Collections.Generic.List[string]
foreach ($name in $checks.Keys) {
    $file = Join-Path $secrets ($name + '.dpapi')
    if (-not (Test-Path -LiteralPath $file)) { Write-Host ('  ' + $name + ' : absent de ce poste, non envoye'); continue }
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Get-Content -LiteralPath $file | ConvertTo-SecureString))
    try { $value = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
    if ($value -cmatch $checks[$name]) { $lines.Add($name + '=' + $value); Write-Host ('  ' + $name + ' : pret a envoyer') }
    else { Write-Host ('  ' + $name + ' : format inattendu (par exemple une cle de bac a sable), non envoye') }
    $value = $null
}
if ($lines.Count -eq 0) { throw 'Aucune cle a envoyer.' }
& scp -q (Join-Path $PSScriptRoot 'serveur\recevoir-cles.sh') ($Server + ':~/waka-installation/recevoir-cles.sh')
if ($LASTEXITCODE -ne 0) { throw 'Connexion au serveur impossible.' }
($lines -join "`n") + "`n" | & ssh $Server $(if ($Demo) { 'sudo bash ~/waka-installation/recevoir-cles.sh /etc/waka-demo/demo.env && sudo systemctl restart waka-demo' } else { 'sudo bash ~/waka-installation/recevoir-cles.sh' })
$lines.Clear()
if ($LASTEXITCODE -ne 0) { throw 'Le serveur a refuse les cles : voir les lignes ci-dessus.' }
