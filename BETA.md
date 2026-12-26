# Beta 2.6.21 - affichage compact et DPI - 25 octobre 2026

Voir UI_DISPLAY_2026-10-25.md. Fenetre compacte conservee a 200 %, textes en
pixels sans double application du DPI, recalcul du fond/region/bouton. Les
integrations beta existantes sont conservees. Les notes ci-dessous sont historiques.

> Synchronisation HTML du 24 octobre : les trois fonctions Chrome reprises dans
> LDLC 2.6.18 sont déjà présentes, identiques, dans cette bêta 2.6.20.
> Les références de source sont actualisées sans remplacer ses autres correctifs
> ni son EXE déjà validé. Voir beta/CHROME_HTML_SYNC_2026-10-24.json.

# LDLC Préparation PC — bêta 2.6.20

Désinstallation automatique de Microsoft Office / Microsoft 365 retirée : plus
d'étape dédiée ni de fonctions de suppression dans le principal ou le worker.
[Périmètre et tests](beta/OFFICE_CONSERVE_2026-10-24.md). Validation native Windows
40080700297 réussie ; EXE 2.6.20 publié, téléchargé et checksum vérifié. Les trois
candidats de production passent aussi leurs suites Windows, sans push de production.

## Historique : livraison 2.6.19

Sur nouvelle demande, le réglage Chrome non confirmé reste informatif et ne
bloque plus la validation ; les vrais échecs d'installation et Adobe restent
signalés. L'ancienne méthode taskbar est confirmée dans les quatre éditions,
avec contrôle des scripts embarqués. Voir
[le périmètre et les tests](beta/CHROME_DIAGNOSTICS_TASKBAR_2026-10-24.md).
Validation native Windows 40078651074 réussie, EXE 2.6.19 publié et checksum
vérifié. Les résultats Windows 11 de la livraison précédente sont conservés
ci-dessous.

## Historique : livraison 2.6.18

Correction ciblée après les vrais essais Windows 11 : la fenêtre compacte pouvait
recouvrir la carte PDF des Paramètres et empêcher son activation. Repli sur le
contrôle d'accessibilité exact, sans clic à travers une fenêtre. Chrome poursuit
les associations HTML même si une confirmation HTTP tarde ; les alias UIA d'un
même bouton ne créent plus une fausse ambiguïté. Seul l'état Windows final alimente
le bilan, avec une rubrique correcte. Publication et essai VM réservés à la bêta.
Voir [les corrections et leur validation](beta/DEFAULT_APPS_VM_2026-10-24.md).
Essai complet sur VM Windows 11 neuve réussi : les cinq logiciels installés,
Chrome et Adobe effectivement définis par défaut, vraie fermeture, **0 erreur /
0 avertissement**, une seule ligne dashboard **« Validé »**.

Sur demande explicite de retrait dans les quatre éditions, Widgets ne bloque
plus la validation et le message réseau de l'écran de fin est retiré si le
rapport est sauvegardé. Le journal et les renvois restent actifs ; les vraies
erreurs restent visibles. Voir [le retrait des alertes](beta/ALERTES_FIN_2026-10-23.md).

La correction précédente 2.6.16 reste conservée : Widgets désinstallé est reconnu après une lecture Appx réussie ; une
lecture refusée reste inconnue. Un envoi sans accusé est affiché « Transmission
non confirmée », car le serveur peut déjà avoir enregistré le rapport. La file
durable et les vrais blocages sont conservés. Voir
[le diagnostic et les tests](beta/WIDGETS_TRANSMISSION_2026-10-23.md).

Correction des faux avertissements Chrome, Widgets et des variantes de détection
PDF Adobe, avec contrôle final Windows en lecture seule. Voir
[les causes et les limites des tests](beta/DEFAULT_WARNINGS_2026-10-23.md).
Cette nouvelle correction est publiée uniquement en bêta. La publication 2.6.14
dans les productions ci-dessous reste inchangée.

La livraison du 22 octobre 2026 est publiée et testée sous Windows. Sur autorisation
explicite de l’utilisateur, ses fonctions acceptées sont aussi intégrées à LDLC,
Numerik’s et ADDON. **Le module carte mère n’est plus réservé à la bêta.**
Voir [la livraison et les preuves Windows](PROMOTION_BETA_2026-10-22.md).

À la fin des applications (60 %), préparation d’un installateur constructeur
vérifié et de son raccourci sur le vrai Bureau, redirection comprise. MSI Center,
ASUS DriverHub, GIGABYTE Control Center ou ASRock APP Shop. Le technicien lance
l’installation manuellement. Les portables sont exclus avant réseau/raccourcis.
Aucun pilote, BIOS, antivirus, module facultatif ou recherche de mise à jour n’est
lancé par cette fonctionnalité. Le repli vers la page officielle est clairement
signalé et ne prétend jamais qu’un installateur a été téléchargé ou installé.

La bêta conserve ses adaptations et son identité. Les interfaces locales des
productions ne sont pas écrasées. Les sources communes sont maintenant synchronisées
avec la livraison LDLC ; `beta/sync.json` donne le commit source et les overlays,
`beta/stable-files.json` leurs empreintes de référence. Le checkout source garde
un ancien changement UI non publié : `SourceWorkingTreeDirty=true` l’indique.

```powershell
# Audit sans écriture : tout retard ou conflit exige une fusion explicite.
./tools/Sync-LDLCBeta.ps1 -StableRepository ../LDLC-Preparation
# Après revue des changements ordinaires :
./tools/Sync-LDLCBeta.ps1 -StableRepository ../LDLC-Preparation -Apply
```

`-AcceptMergedOverlays` ne s’utilise qu’après revue/fusion des adaptations signalées.
Le helper ne pousse pas et ne copie jamais les EXE stables. Chaque correction
future doit conserver cette synchronisation. Les exceptions de publication
autorisées sont consignées dans AGENTS.md ; ne pas en déduire une autorisation
générale de déployer Apps Script ou de publier un autre travail.

Utiliser `dist/LDLCPreparationPC.exe` de ce dépôt. Le workflow manuel
`beta-validation.yml` compile, teste et ouvre quatre fois son EXE avant publication.
Les installations matérielles sont simulées ; les téléchargements/signatures et
raccourcis réels sont distingués dans le rapport. Un GPU physique et l’épingle
Chrome visible restent à vérifier sur poste. Les anciennes notes dans `beta/`
et PASSATION_PROJET.md retracent les états antérieurs et leurs limites.

## All in App 2.7.5

L’aperçu Windows contrôle la position et la hauteur des pixels du libellé Quitter dans la capture de l’EXE compilé.
