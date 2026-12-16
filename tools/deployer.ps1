param(
    # Le compte et l'adresse du serveur OVH, par exemple ubuntu@51.68.10.20 (donnes par OVH a la creation du VPS).
    [Parameter(Mandatory = $true)][string]$Server,
    # Le dossier de livraison cree par tools\build-release.ps1 ; par defaut le plus recent.
    [string]$Delivery,
    [string]$PrivateRoot
)
# Windows PowerShell 5.1 (-File, parametre obligatoire) : $PSScriptRoot est vide dans les valeurs par defaut de param.
if (-not $PrivateRoot) { $PrivateRoot = & (Join-Path $PSScriptRoot 'private-root.ps1') }
# Depose une livraison (serveur, application web, administration) sur le serveur OVH et redemarre WAKA.
# Utilise ssh et scp de Windows : la connexion demande ta cle SSH ou ton mot de passe OVH, tapes par toi seul.
$ErrorActionPreference = 'Stop'
if ($Server -notmatch '^[a-z_][a-z0-9_-]{0,31}@[A-Za-z0-9.:-]{3,253}$') { throw 'Serveur attendu sous la forme compte@adresse, par exemple ubuntu@51.68.10.20.' }
if (-not $Delivery) {
    $Delivery = Get-ChildItem -LiteralPath (Join-Path $PrivateRoot 'livraisons') -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Delivery -or -not (Test-Path -LiteralPath (Join-Path $Delivery 'waka-backend.jar'))) {
    throw 'Aucune livraison complete : lancer tools\build-backend.ps1 puis tools\build-release.ps1.'
}
$serveur = Join-Path $PSScriptRoot 'serveur'
Write-Host ('Livraison : ' + $Delivery)
& ssh $Server 'rm -rf /tmp/waka-livraison /tmp/waka-scripts && mkdir -p -m 700 /tmp/waka-livraison /tmp/waka-scripts'
if ($LASTEXITCODE -ne 0) { throw 'Connexion SSH au serveur impossible.' }
& scp -r -q (Join-Path $Delivery 'waka-backend.jar') (Join-Path $Delivery 'web') (Join-Path $Delivery 'admin') ($Server + ':/tmp/waka-livraison/')
if ($LASTEXITCODE -ne 0) { throw 'Envoi de la livraison impossible.' }
# Le carnet du fondateur reste hors de Git (dossier prive) ; seul le super administrateur le lit sur le serveur.
$carnet = Join-Path (Split-Path -Parent $PSScriptRoot) 'prive\carnet-fondateur.md'
if (Test-Path -LiteralPath $carnet -PathType Leaf) {
    & scp -q $carnet ($Server + ':/tmp/waka-livraison/carnet-fondateur.md')
    if ($LASTEXITCODE -ne 0) { throw 'Envoi du carnet du fondateur impossible.' }
}
# Le modele Caddy suit la livraison : les en-tetes de securite du site (CSP) restent a jour.
# La protection de la base aussi, installee seulement si proteger-base.sh l'a deja ete.
& scp -q (Join-Path $serveur 'installer-livraison.sh') (Join-Path $serveur 'Caddyfile.modele') (Join-Path $serveur 'preparer-base.sh') (Join-Path $serveur 'proteger-base.sh') (Join-Path $serveur 'resceller-argent.sh') ($Server + ':/tmp/waka-scripts/')
if ($LASTEXITCODE -ne 0) { throw 'Envoi du script impossible.' }
& ssh -t $Server 'sudo bash /tmp/waka-scripts/installer-livraison.sh'
if ($LASTEXITCODE -ne 0) { throw 'WAKA n a pas demarre sur le serveur : voir les lignes ci-dessus.' }
Write-Host 'Deploiement termine.'
