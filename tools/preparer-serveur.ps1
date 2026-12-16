param(
    # Le compte et l'adresse du serveur OVH, par exemple ubuntu@51.68.10.20.
    [Parameter(Mandatory = $true)][string]$Server,
    # Le nom de domaine de Ouimoon, par exemple ouimoon.com (ses noms doivent deja pointer vers l'IP du serveur).
    [Parameter(Mandatory = $true)][string]$Domain
)
# Premiere mise en place du serveur OVH, une seule fois : envoie les scripts d'installation et lance l'installation.
# La connexion demande ta cle SSH ou ton mot de passe OVH, tapes par toi seul.
$ErrorActionPreference = 'Stop'
if ($Server -notmatch '^[a-z_][a-z0-9_-]{0,31}@[A-Za-z0-9.:-]{3,253}$') { throw 'Serveur attendu sous la forme compte@adresse.' }
$Domain = $Domain.Trim().ToLowerInvariant()
if ($Domain -notmatch '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$') { throw 'Nom de domaine invalide.' }
$serveur = Join-Path $PSScriptRoot 'serveur'
foreach ($name in 'installer-serveur.sh', 'configurer-services.sh', 'installer-livraison.sh', 'preparer-base.sh', 'proteger-base.sh', 'resceller-argent.sh', 'waka.service', 'Caddyfile.modele') {
    $text = [IO.File]::ReadAllText((Join-Path $serveur $name))
    if ($text.Contains("`r")) { throw ($name + ' a des fins de ligne Windows : recloner le depot (.gitattributes) avant d envoyer.') }
}
& ssh $Server 'mkdir -p ~/waka-installation'
if ($LASTEXITCODE -ne 0) { throw 'Connexion SSH au serveur impossible.' }
& scp -q (Join-Path $serveur '*') ($Server + ':~/waka-installation/')
if ($LASTEXITCODE -ne 0) { throw 'Envoi des scripts impossible.' }
& ssh -t $Server "cd ~/waka-installation && sudo bash installer-serveur.sh $Domain && sudo bash configurer-services.sh"
if ($LASTEXITCODE -ne 0) { throw 'L installation s est arretee : voir les lignes ci-dessus.' }
Write-Host 'Serveur pret. Etape suivante : tools\build-release.ps1 puis tools\deployer.ps1.'
