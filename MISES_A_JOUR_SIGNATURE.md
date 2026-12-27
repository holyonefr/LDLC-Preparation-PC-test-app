# Signature et distribution All in App

Le dépôt public [holyonefr/All-in-App-Releases](https://github.com/holyonefr/All-in-App-Releases) contient la distribution, sans sources applicatives ni clé privée. La clé publique officielle RSA 3072 bits est intégrée aux quatre profils `sync/update-trust.json`. Elle est utilisée à partir de la première version publique, 2.7.1. Les candidats 2.7.0 doivent être remplacés une fois sur les clés USB.

Empreinte SHA-256 SPKI : `BA2C8F1A0192FDDCDE98A7D94ECD935A0DDB79C0529A0BBDCA4D209574834E9B`.

La clé privée est conservée hors Git dans un dossier protégé. La sauvegarde PKCS8 est chiffrée. Son code de récupération doit être conservé séparément. **Récupérer cette sauvegarde et conserver le même signataire pour les prochaines versions.** Ne jamais ajouter la clé privée, son mot de passe ou des paramètres de technicien aux dépôts, aux releases ou aux clés USB d’exploitation. Le build refuse les paramètres RSA privés et embarque uniquement un XML public canonique.

## Première installation

Les anciennes applications dépourvues du composant de mise à jour et de cette clé publique doivent recevoir une première fois le nouvel EXE validé. Ce déploiement initial est nécessaire ; les versions suivantes sont proposées automatiquement au démarrage.

Chaque édition conserve son identité, ses boutiques, ses paramètres et son catalogue. Le dépôt source et l’édition sont embarqués à partir du dépôt Git exact. La configuration USB n’est jamais une racine de confiance. LDLC, NUMERIKS, ADDON et BETA sont distincts, y compris lorsque LDLC et la bêta utilisent le même nom interne.

Les noms publics sont donc uniques :

| Édition | EXE public | Manifeste |
|---|---|---|
| LDLC | AllInApp-LDLC-2.7.1.exe | update-LDLC.json |
| Numerik’s | AllInApp-NUMERIKS-2.7.1.exe | update-NUMERIKS.json |
| ADDON | AllInApp-ADDON-2.7.1.exe | update-ADDON.json |
| Bêta | AllInApp-BETA-2.7.1.exe | update-BETA.json |

À partir de 2.7.6, le programme installe l’EXE dans le même dossier sous le nom officiel de la nouvelle version, puis retire le fichier qui l’a lancé. Il conserve les fichiers de paramètres. Un test natif vérifie le lancement du binaire renommé sans fichier de configuration compagnon.

## Publier une version validée

1. Incrémenter `sync/core-version.json`, compiler séparément les quatre éditions sous Windows, exécuter les vérifications et conserver les preuves et SHA256. Une version suivante doit être strictement supérieure à celle installée.
2. Copier chaque EXE validé vers son nom public unique, sans changer ses octets. Signer le manifeste depuis le fichier original validé. Exemple Windows PowerShell, avec la clé privée sauvegardée sur un emplacement privé :

```powershell
./tools/New-PreparationUpdateManifest.ps1 `
  -Executable ./dist/LDLCPreparationPC.exe `
  -Edition LDLC -Tag v2.7.1 `
  -ReleaseRepository holyonefr/All-in-App-Releases `
  -AssetName AllInApp-LDLC-2.7.1.exe `
  -PrivateKeyXmlPath X:\PublicationPrivee\All-in-App-signing-private.xml `
  -OutputPath ./dist/update-LDLC.json
```

3. Faire de même avec NUMERIKS, ADDON et BETA. Le signataire vérifie la version et l’identité interne du binaire : métadonnées d’assembly LDLC/NUMERIKS/BETA et produit ADDON distinct. Hors Windows, `-NativeValidationPath` est obligatoire : preuve de compilation Windows liée au dépôt, commit, run, identité et SHA256 exact du fichier. Ne fournir que la preuve vérifiée du workflow officiel.
4. Créer une GitHub Release officielle non brouillon, non prerelease, avec le tag indiqué, les quatre EXE publics et les quatre manifestes. Garder les assets de chaque édition dans la dernière release. Ne jamais téléverser la clé privée. Une release candidate ne constitue pas une livraison stable validée.
5. Tester une ancienne version équipée du composant et de la clé publique, la version courante, le mode hors connexion, une mauvaise édition, une signature altérée et les cas de restauration.

Le manifeste contient le dépôt source, l’édition, la version réelle de l’EXE, l’URL exacte, sa taille et son SHA256. Son enveloppe RSA SHA256 signe les octets UTF8 exacts du payload. Son expiration est de 90 jours par défaut, configurable à la signature ; renouveler le manifeste signé si de très anciennes versions doivent encore rejoindre la version courante.

## Fonctionnement et limites

Le client utilise la route GitHub `releases/latest/download/update-EDITION.json`, qui sélectionne la dernière release officielle. Aucun jeton ni appel à l’API GitHub limitée à 60 requêtes anonymes par heure n’est nécessaire. La lecture du manifeste est bornée en taille et en durée. Une erreur réseau permet de continuer normalement sans mise à jour.

Après accord, le téléchargement affiche sa progression. Le helper PowerShell indépendant attend la fin du parent et reprend les verrous d’interface et de préparation. Le worker conserve un verrou machine pendant son travail, même si l’interface se ferme anormalement. Le helper vérifie l’empreinte et l’identité interne, exécute le `-SelfTest` contractuel, copie sur le volume cible, force l’écriture du fichier et vérifie le nouveau fichier avant de le lancer. Il conserve l’ancien EXE jusqu’au démarrage du nouveau et refuse tout écrasement du nom de destination.

Les tests natifs couvrent les vrais boutons et processus avec des réponses GitHub simulées, la signature, la mauvaise édition, les paramètres, les verrous et les échecs d’écriture. Les supports FAT32/exFAT/NTFS sont testés sur des volumes VHDX dédiés ; ils ne sont pas des clés physiques.

Sur FAT/exFAT, les renommages ne forment pas une transaction résistante à une coupure physique. Ne pas retirer la clé pendant l’opération. Le composant ne modifie que l’EXE : si une future version exige une nouvelle configuration runtime ou des fichiers annexes, faire évoluer et valider le contrat de paquet avant de la publier.

Une rotation de clé exige une migration de confiance validée ; ne pas créer une nouvelle autorité à chaque release.

À partir de 2.7.4, le clic sur **Mettre à jour maintenant** suffit pour remplacer l’EXE et ouvrir la nouvelle version. La version installée déclenche sa propre mise à jour. La 2.7.3 affiche donc encore son bouton **Lancer All in App** pendant le passage automatique à la 2.7.4.

Si le contrôle d’application de Windows bloque l’autotest du fichier téléchargé, le remplacement s’arrête avant de modifier l’EXE. Le journal CodeIntegrity du poste permet d’identifier la règle en cause. La signature du manifeste et la signature Authenticode du fichier EXE répondent à deux contrôles différents.

Si un ancien updater lance la 2.7.6 sous un ancien nom officiel, la 2.7.6 vérifie son empreinte dans le manifeste signé de sa version, se relance sous le nom correct puis retire le fichier au nom précédent.

La 2.7.7 affiche la nouvelle fenêtre de confirmation commune LDLC / Numerik’s. La version proposée vient du manifeste signé. Elle apparaît lors des recherches lancées depuis la 2.7.7.

## Candidat 2.7.8
La fenêtre est gérée par le processus de mise à jour dans un espace privé.
Le téléchargement et les contrôles sont indépendants du rendu. Le bouton de lancement
est disponible après vérification, suppression de l’ancien nom et au minimum cinq secondes.
La copie de restauration privée est conservée jusqu’au choix final. Les raccourcis locaux,
du bureau et du menu Démarrer qui ciblent exactement l’ancien chemin sont adaptés.
Le premier passage depuis une version plus ancienne utilise son interface embarquée.
Les tests natifs emploient des réponses de dépôt contrôlées et des processus Windows.
