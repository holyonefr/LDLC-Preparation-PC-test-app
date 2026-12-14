# Signature et distribution All in App

Le dépôt public de distribution est [holyonefr/All-in-App-Releases](https://github.com/holyonefr/All-in-App-Releases). Le propriétaire l’a créé après le refus de création par la connexion ; les droits de publication et le README ont ensuite été vérifiés. Aucun EXE ni manifeste non signé n’y est publié.

Le candidat ne contient aucune clé privée. La clé publique vide désactive les mises à jour. La première installation du nouvel EXE validé sur chaque clé USB reste manuelle ; les anciennes versions ne possèdent pas de programme de mise à jour.

## Préparer la confiance sur un poste de publication maîtrisé

Créer une clé RSA de 3072 bits minimum, hors de tous les dépôts, sur un support chiffré conservé hors ligne. Exemple Windows PowerShell, dans un répertoire privé dont les droits sont déjà restreints au responsable de publication :

```powershell
$rsa = New-Object Security.Cryptography.RSACryptoServiceProvider(3072)
$rsa.PersistKeyInCsp = $false
try {
    [IO.File]::WriteAllText('X:\PublicationPrivee\update-private.xml', $rsa.ToXmlString($true))
    [IO.File]::WriteAllText('X:\PublicationPrivee\update-public.xml', $rsa.ToXmlString($false))
} finally { $rsa.Dispose() }
```

Ne jamais commiter `update-private.xml`, le mettre dans une release, l’envoyer dans le chat, ni le copier sur les clés des techniciens. Son vol permettrait de signer des mises à jour malveillantes. Garder une sauvegarde chiffrée hors ligne. La clé de test créée en mémoire par les tests n’est pas une clé de publication.

Dans CHAQUE dépôt, remplir `sync/update-trust.json` :

```json
{
  "SchemaVersion": 1,
  "ReleaseRepository": "holyonefr/All-in-App-Releases",
  "PublicKeyXml": "<RSAKeyValue>...uniquement Modulus et Exponent...</RSAKeyValue>"
}
```

Le dépôt de distribution peut être distinct des sources privées. Un dépôt public expose ses EXE et manifestes, pas les sources privées. Aucun jeton GitHub ne doit être embarqué. Pour une distribution privée, prévoir une authentification des techniciens et un canal autorisé ; le candidat ne prétend pas résoudre cette authentification.

Le build embarque l’identité source et l’édition à partir du dépôt Git exact. Le manifeste ne suffit pas : le signataire et le helper vérifient aussi la version et l’identité interne de l’EXE avant de l’exécuter (métadonnées d’assembly LDLC/NUMERIKS/BETA et produit ADDON distinct). La clé embarquée est réexportée en XML public canonique ; les paramètres privés sont refusés. La configuration USB n’est jamais utilisée comme racine de confiance. LDLC, NUMERIKS, ADDON et BETA sont distincts, même sur un dépôt de distribution commun. La bêta ne remplace jamais LDLC. Les paramètres, fonds, logos et configurations métier restent locaux.

## Publier une version après validation

1. Compiler séparément les quatre éditions sous Windows, tester chaque EXE et conserver ses preuves et empreintes. Le candidat actuel est 2.7.0.0. Une prochaine version doit être strictement supérieure.
2. Sur le poste de publication, signer les manifestes des EXE réellement validés. Exemple LDLC :

```powershell
./tools/New-PreparationUpdateManifest.ps1 `
  -Executable ./dist/LDLCPreparationPC.exe `
  -Edition LDLC -Tag v2.7.0 `
  -ReleaseRepository holyonefr/All-in-App-Releases `
  -PrivateKeyXmlPath X:\PublicationPrivee\update-private.xml `
  -OutputPath ./dist/update-LDLC.json
```

3. Faire de même avec NUMERIKS, ADDON et BETA, et les noms `update-NUMERIKS.json`, `update-ADDON.json`, `update-BETA.json`. Chaque manifeste inclut le dépôt source, l’édition, la version lue dans l’EXE, l’URL exacte, la taille et le SHA256 ; son enveloppe RSA SHA256 signe les octets UTF8 exacts. L’expiration est de 90 jours par défaut, configurable à la signature. Prévoir son renouvellement si une ancienne version doit encore rejoindre la version courante.
4. Créer une GitHub Release officielle non brouillon, non prerelease, avec le tag indiqué, les EXE et les quatre manifestes. Le candidat consulte la dernière release officielle ; garder les assets de chaque édition dans cette release. Ne jamais téléverser la clé privée. Publier uniquement après accord de livraison et validation réelle.
5. Tester avec une ancienne version dotée du composant et de la clé publique, puis avec la version courante, hors connexion, manifeste altéré, mauvaise édition, clé USB verrouillée et restauration. Les tests de signature et le helper natif ne remplacent pas ces essais de distribution et de support amovible.

Le téléchargement est limité en taille et en durée ; les erreurs réseau permettent de continuer sans mise à jour. Après accord, le helper attend la fermeture du parent et reprend le mutex de préparation. Il vérifie les empreintes, exécute le `-SelfTest` contractuel du nouveau binaire, copie sur le volume cible, sauvegarde puis remplace l’EXE, vérifie et relance. Les échecs de remplacement restaurent la sauvegarde. Un échec de démarrage détecté immédiatement permet aussi la restauration si aucune autre instance n’a démarré. Une panne plus tardive reste à diagnostiquer ; la sauvegarde unique `.backup-*` est conservée.

Sur FAT/exFAT les renommages ne forment pas une transaction résistante à une coupure physique. Ne pas retirer la clé pendant l’opération. Tester le matériel réel, l’espace libre, les droits et l’antivirus. Le candidat ne modifie que l’EXE : si une future version exige une nouvelle configuration runtime ou des fichiers annexes, faire évoluer et valider le contrat de paquet avant de la publier.

Une rotation de clé exige une migration de confiance validée ; ne pas remplacer simplement la clé de signature côté serveur en supposant que les anciennes applications lui feront confiance.
