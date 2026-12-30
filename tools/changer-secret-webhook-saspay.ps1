param(
    # Le compte et l'adresse du serveur Ouimoon.
    [string]$Server = 'ubuntu@149.202.45.176',
    # Renvoie le secret deja enregistre sur ce poste, par exemple si la connexion au serveur a echoue.
    [switch]$DepuisCePoste,
    [string]$PrivateRoot
)
# Nouveau secret de signature du webhook SasPay (17 decembre 2026 : SasPay ne sait plus lire l'ancien, il faut le changer).
# SasPay ne montre le nouveau secret qu'une fois : le copier dans SasPay, puis lancer ce script. Il le prend dans le
# presse-papiers, l'enregistre d'abord sur ce poste protege par Windows (DPAPI), l'envoie seul au serveur par la connexion
# SSH chiffree sur l'entree standard, puis vide le presse-papiers. Jamais affiche, jamais en argument d'une commande.
# Aucune autre cle n'est lue ni envoyee. Le serveur redemarre (une dizaine de secondes) pour en tenir compte.
$ErrorActionPreference = 'Stop'
if (-not $PrivateRoot) { $PrivateRoot = & (Join-Path $PSScriptRoot 'private-root.ps1') }
if ($Server -notmatch '^[a-z_][a-z0-9_-]{0,31}@[A-Za-z0-9.:-]{3,253}$') { throw 'Serveur attendu sous la forme compte@adresse.' }
$name = 'WAKA_SASPAY_WEBHOOK_SECRET'
$secrets = Join-Path $PrivateRoot 'Secrets'
$file = Join-Path $secrets ($name + '.dpapi')
# Les caracteres que le fichier des secrets du serveur garde tels quels (ni guillemet, ni barre oblique inverse).
$pattern = '^[A-Za-z0-9_+/=.:~-]{16,300}$'

if ($DepuisCePoste) {
    if (-not (Test-Path -LiteralPath $file)) { throw 'Aucun secret de webhook sur ce poste.' }
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Get-Content -LiteralPath $file | ConvertTo-SecureString))
    try { $secret = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
} else {
    $secret = ([string](Get-Clipboard -Raw)).Trim()
}

# Une autre valeur copiee par erreur ne remplace jamais le secret. Rien de ce qui a ete lu n'est affiche.
$wrong = $null
if ($secret.Length -eq 0) { $wrong = 'Le presse-papiers est vide.' }
elseif ($secret -cmatch '^(sk_|pk_|coom_|AIza)') { $wrong = 'C est une autre cle, pas le secret du webhook.' }
elseif ($secret -match '^https?:|ouimoon\.com|saspay\.me') { $wrong = 'C est une adresse, pas le secret du webhook.' }
elseif ($secret -cnotmatch $pattern) { $wrong = 'Ce qui est copie ne ressemble pas a un secret (' + $secret.Length + ' caracteres).' }
if ($wrong) {
    $secret = $null
    Write-Host ($wrong + ' Rien n a change.')
    Write-Host 'Dans SasPay, copie le nouveau secret de signature du webhook, puis relance cette commande.'
    exit 1
}

if (-not $DepuisCePoste) {
    $null = New-Item -ItemType Directory -Path $secrets -Force
    ConvertTo-SecureString $secret -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $file
    Set-Clipboard -Value ' '
    Write-Host ('1. Secret lu (' + $secret.Length + ' caracteres), enregistre sur ce poste. Presse-papiers vide.')
}
Write-Host '2. Envoi au serveur, puis redemarrage : une dizaine de secondes...'
$retry = 'Le secret est garde sur ce poste. Relance la meme commande en ajoutant a la fin : -DepuisCePoste'
# recevoir-cles.sh est celui deja present sur le serveur : il peut etre plus recent que celui de ce dossier.
& ssh $Server 'test -f ~/waka-installation/recevoir-cles.sh'
if ($LASTEXITCODE -ne 0) { $secret = $null; Write-Host 'Connexion au serveur impossible.'; Write-Host $retry; exit 1 }
$answer = ($name + '=' + $secret + "`n") | & ssh $Server 'sudo bash ~/waka-installation/recevoir-cles.sh'
$code = $LASTEXITCODE
$secret = $null
$answer | ForEach-Object { Write-Host ('   ' + $_) }
$text = $answer -join "`n"
if ($code -ne 0 -or $text -notmatch [regex]::Escape($name + ' : recu')) { Write-Host 'Le serveur n a pas enregistre le secret.'; Write-Host $retry; exit 1 }
if ($text -notmatch 'Ouimoon est demarre\.') { Write-Host 'Secret enregistre, mais Ouimoon n a pas dit qu il est demarre : previens l equipe technique tout de suite.'; exit 1 }
Write-Host '3. C est fait. Retourne dans SasPay et reactive le webhook.'
