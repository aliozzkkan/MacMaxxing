<div align="center">

<img src="../../Resources/MacMaxxingIcon.png" width="112" alt="Icône de l’app MacMaxxing" />

# MacMaxxing

**Votre Mac. Au meilleur de lui-même.**

Un centre de contrôle natif logé dans l’encoche. Widgets, étagères, historique du presse-papiers,<br />
usage de l’IA, énergie et santé du système — à un coup d’œil, en haut de votre écran.

[![Version](https://img.shields.io/badge/version-2.0.3-2ea44f?style=flat-square&labelColor=0d1117)](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)
[![macOS](https://img.shields.io/badge/macOS-14%2B-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#compatibilité)
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#compatibilité)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white&labelColor=0d1117)](../../Package.swift)
[![Licence : GPLv3](https://img.shields.io/badge/licence-GPLv3-1f2937?style=flat-square&labelColor=0d1117)](../../LICENSE)

**[Télécharger pour Mac](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)** &nbsp;·&nbsp; **[Site web](https://macmaxxing.appnor.io/)** &nbsp;·&nbsp; **[Documentation](#documentation)**

[English](../../README.md) · [Türkçe](README.tr.md) · [Deutsch](README.de.md) · **Français** · [Español](README.es.md)

<br />

<img src="images/2.0/01-island-home.png" width="860" alt="L’île du notch de MacMaxxing 2.0 en Liquid Glass avec les widgets Énergie, Rester éveillé et System Health" />

<sub>L’image du haut montre MacMaxxing 2.0 capturé sur un vrai Mac avec un profil neuf ; les valeurs sont mesurées en direct. Les images de fonctionnalités ci-dessous montrent l’interface 1.1.x sous forme de rendus SwiftUI natifs avec des données d’exemple inventées. L’interface est en anglais.</sub>

</div>

<br />

Sur un MacBook à encoche, MacMaxxing transforme la zone autour de l’encoche en un espace compact pour vos outils. Sur un écran sans encoche, il devient une capsule en haut au centre. Choisissez vos widgets, organisez-les à votre façon et n’ouvrez les détails qu’au besoin. Développé avec Swift, SwiftUI et AppKit.

## Installation

**Homebrew**

```bash
brew install --cask aliozzkkan/tap/macmaxxing
```

**DMG** — téléchargez la [dernière version](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3), ouvrez-la et faites glisser **MacMaxxing.app** dans **Applications**. Les versions sont signées Developer ID et notariées par Apple ; l’app se met à jour via Sparkle.

> **Version stable et `main` :** la version stable est la **2.0.3** (tag [`v2.0.3`](https://github.com/aliozzkkan/MacMaxxing/tree/v2.0.3)). `main` est la branche de développement : elle contient déjà des changements qui ne sont pas encore publiés et n’ont pas tous été testés sur du vrai matériel. Pour compiler l’app publiée depuis les sources, utilisez `v2.0.3`.

<details>
<summary>Mettre à jour une installation Homebrew existante</summary>

```bash
brew update
brew upgrade --cask --greedy aliozzkkan/tap/macmaxxing
```

</details>

## Pourquoi MacMaxxing

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/02-ai-usage-center.png" width="100%" alt="AI Usage Center" />
      <p><b>AI Usage Center</b><br />Quotas restants et heures de réinitialisation de fournisseurs comme Codex, Claude, Windsurf et Cursor, avec une frise indiquant quelle limite se réinitialise en premier.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/03-media-capsule.png" width="100%" alt="Capsule multimédia, compacte et étendue" />
      <p><b>Capsule multimédia</b><br />Contrôlez Apple Music, Spotify et les médias des navigateurs compatibles depuis l’encoche — en mode compact, ou étendu avec les titres à venir.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/04-clipboard-history.png" width="100%" alt="Historique du presse-papiers" />
      <p><b>Historique du presse-papiers</b><br />Historique consultable des textes, fichiers et images, avec épinglage, exclusions d’apps et réglages de conservation.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/05-secure-shelf.png" width="100%" alt="Secure Shelf" />
      <p><b>Secure Shelf</b><br />Un coffre chiffré pour vos fichiers et notes sur ce Mac. Déverrouillage par Touch ID ou mot de passe du Mac.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/06-file-shelf.png" width="100%" alt="Étagère de fichiers" />
      <p><b>Étagère de fichiers</b><br />Déposez fichiers, liens et textes sur la poignée pour garder la suite à portée de main.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/07-keep-awake.png" width="100%" alt="Keep Awake" />
      <p><b>Keep Awake</b><br />Restez éveillé pour une durée, jusqu’à une heure précise ou indéfiniment — avec mode capot fermé et protection batterie faible.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/08-system-health.png" width="100%" alt="System Health" />
      <p><b>System Health</b><br />Processeur, mémoire, GPU, disque, réseau et état thermique sur une même échelle.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/09-power.png" width="100%" alt="Puissance actuelle" />
      <p><b>Flux énergétique</b><br />Entrée de l’adaptateur, consommation du système, charge de la batterie et part estimée par app, côte à côte.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/10-internet-health.png" width="100%" alt="Internet Health" />
      <p><b>Internet Health</b><br />Débit descendant, ping et perte de paquets, avec un test de vitesse à la demande.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/11-widget-library.png" width="100%" alt="Bibliothèque de widgets" />
      <p><b>Bibliothèque de widgets</b><br />Parcourez les widgets par catégorie, prévisualisez-les en direct et n’ajoutez que l’essentiel.</p>
    </td>
  </tr>
</table>

**Également inclus :** Quick Notes avec aperçu Markdown, lecture de texte et de QR codes sur l’appareil, un téléprompteur, la recherche de commandes (**Control + Option + Espace**), le son par application (macOS 14.4+), Calendrier et Rappels, extraits de texte, aperçu et annotation des captures, téléchargement vidéo/MP3, choix de la sortie audio, inspection des serveurs locaux, état Time Machine, batteries des appareils et commandes Sony WH-1000XM6. Certains widgets demandent des autorisations, la configuration d’un fournisseur ou du matériel compatible.

<sub>Les captures sont des rendus SwiftUI natifs de l’interface 1.1.x avec des données d’exemple inventées ; la 2.0 utilise par défaut le nouveau style Liquid Glass. Noms d’apps, quotas et valeurs sont illustratifs, pas des mesures.</sub>

## Nouveautés de la 2.0

<table>
  <tr>
    <td width="33%" valign="top"><img src="images/2.0/02-island-media.png" width="100%" alt="Onglet Médias avec le lecteur et le volume par app" /><p align="center"><b>Médias</b></p></td>
    <td width="33%" valign="top"><img src="images/2.0/03-island-widgets.png" width="100%" alt="Onglet Widgets avec Médias, System Health, Minuteur de concentration, Historique du presse-papiers, Énergie et Rester éveillé" /><p align="center"><b>Widgets</b></p></td>
    <td width="33%" valign="top"><img src="images/2.0/04-command-palette.png" width="100%" alt="Palette de commandes (Contrôle + Option + Espace)" /><p align="center"><b>Palette de commandes</b></p></td>
  </tr>
</table>

<sub>Captures réelles de la 2.0 sur un Mac avec un profil neuf, devant un fond de test. Le morceau et les entrées du presse-papiers sont des exemples inventés ; les valeurs d’énergie et système sont mesurées en direct.</sub>

- **Style Liquid Glass, activé par défaut.** Le panneau jaillit de l’encoche avec un mouvement souple et utilise le verre de macOS. L’encoche s’ouvre en îlot compact avec les onglets Accueil, Médias, Étagère et Widgets, et un écran d’accueil personnalisable.
- **Activités en direct à l’encoche.** Lecture en cours, charge, batterie Bluetooth, réunions à venir, limites d’IA, téléchargements et minuteurs apparaissent dans une petite bande de chaque côté de l’encoche ; les changements de volume et de luminosité s’affichent via un indicateur qui en sort.
- **Paquets de widgets.** Chaque widget est désormais un paquet à part que vous installez depuis la bibliothèque, mettez à jour avec votre accord, restaurez ou supprimez. Votre tableau de bord 1.x est conservé tel quel ; les fichiers `.mxwidget` s’installent par glisser-déposer ou double-clic.
- **Widget Trafic des apps.** Affiche quelle app télécharge et envoie quoi ; avec l’extension facultative Network Guard, vous pouvez aussi couper Internet à une app ou limiter son débit.
- **Palette de commandes enrichie (2.0.2).** Sélecteur d’emojis, lanceur d’apps, recherche tolérante aux fautes qui favorise vos usages et liste « Récents ».
- **Corrections importantes.** Hide Notch fonctionne aussi sur les fonds d’écran clairs, « Se connecter à Claude Code » ne bloque plus l’app et le panneau se ferme quand vous cliquez à l’extérieur. Les mises à jour intégrées refonctionnent depuis la 2.0.1 ; si vous êtes en 2.0.0, installez la 2.0.2 à la main une fois (`brew upgrade --cask macmaxxing` ou le bouton Télécharger).

Notes complètes : [docs/releases/2.0.3.md](../../docs/releases/2.0.3.md) et [docs/releases/2.0.0.md](../../docs/releases/2.0.0.md) (en turc).

## Prise en main

1. Ouvrez MacMaxxing et affichez le tableau de bord avec la poignée en haut de l’écran.
2. Ouvrez la **bibliothèque de widgets** et ajoutez les outils de votre choix.
3. Faites un clic droit sur un widget pour régler sa taille, son apparence et son contenu (aussi dans **Réglages → Widgets**).
4. Cliquez sur le titre d’un widget pour ouvrir sa vue détaillée.
5. Appuyez sur **Control + Option + Espace** pour les commandes : recherchez, choisissez avec ↑/↓, lancez avec Entrée, fermez avec Échap.

## Compatibilité

| | |
| :--- | :--- |
| **Système** | macOS 14.0 ou ultérieur |
| **Mac** | Apple Silicon (série M). Intel n’est pas vérifié ; le cask Homebrew requiert arm64. |
| **Encoche** | Facultative — les écrans sans encoche affichent une capsule en haut au centre |
| **Son par application** | macOS 14.4+, formats audio compatibles et autorisation d’audio système |

Les fonctions liées à un fournisseur ou à un appareil n’affichent que ce que leur source peut fournir. Les quotas d’IA varient selon les forfaits, et les valeurs d’énergie par app sont des estimations, pas des mesures exactes de macOS.

<details>
<summary><b>Autorisations et confidentialité</b></summary>
<br />

MacMaxxing ne lit des données locales que pour les fonctions que vous utilisez ; les fonctions réseau facultatives contactent leurs propres fournisseurs. « Local » ne veut pas dire que chaque élément stocké est chiffré.

| | |
| :--- | :--- |
| **Historique du presse-papiers** | Lit les textes, références de fichiers et images copiés. L’historique est stocké dans `~/Library/Application Support/MacMaxxing/history.json` et n’est **pas** chiffré. Capacité, épinglage, exclusions et conservation sont réglables. |
| **Secure Shelf** | Chiffre fichiers, noms et notes avec AES-GCM ; se déverrouille par Touch ID ou mot de passe de session. Les copies exportées ne sont pas chiffrées. Pas de synchronisation cloud ni de clé de récupération portable. |
| **Captures et OCR** | Utilise l’accès aux dossiers ; la capture d’une zone requiert l’autorisation d’enregistrement de l’écran. La reconnaissance de texte et de QR s’effectue sur votre Mac. |
| **Calendrier et Rappels** | Nécessite l’autorisation macOS correspondante pour afficher vos entrées. |
| **Caméra et micro** | Utilisés pour l’aperçu/l’enregistrement caméra et les fonctions associées du téléprompteur. |
| **Médias et Bluetooth** | Les Apple Events contrôlent les lecteurs et navigateurs compatibles. L’intégration Sony nécessite le Bluetooth et un casque compatible. |
| **Son par application** | Nécessite l’autorisation d’enregistrement de l’audio système. Le son est routé pendant la session et jamais enregistré dans un fichier. |
| **AI Usage Center** | Peut réutiliser des sessions d’outils locales et n’envoie un identifiant de session qu’au point d’accès de quota du fournisseur concerné. Les résultats d’usage sont mis en cache, pas les clés de session. |
| **Internet, téléchargements et mises à jour** | Les tests de vitesse téléchargent des données auprès de services de mesure. Les liens vidéo sont envoyés à leur site source ; des copies vérifiées de yt-dlp/FFmpeg sont téléchargées si nécessaire. Sparkle consulte le flux de mise à jour configuré. |

Plus de détails dans [PRIVACY.md](../../PRIVACY.md) et le [guide Secure Shelf](../../docs/SECURE_SHELF.md).

</details>

<details>
<summary><b>Compiler depuis les sources</b></summary>
<br />

**Prérequis :** macOS 14 ou ultérieur et Xcode complet avec une chaîne d’outils Swift 6 (la CI utilise Xcode 26.3 / Swift 6.2). Adaptez `DEVELOPER_DIR` si Xcode est installé ailleurs. La première compilation télécharge Sparkle.

```bash
git clone https://github.com/aliozzkkan/MacMaxxing.git
cd MacMaxxing
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
swift build                      # compiler tous les modules
swift test                       # lancer la suite de tests
./scripts/build_debug_app.sh     # assembler et signer dist/MacMaxxing.app (debug)
open dist/MacMaxxing.app
```

`scripts/build_debug_app.sh` compile un bundle de debug, y intègre Sparkle et l’adaptateur MediaRemote, et le signe avec l’identité choisie par `scripts/select_signing_identity.sh`. `scripts/relaunch_debug_app.sh` quitte proprement une copie de debug en cours, recompile avec ce script et relance l’app.

**Ce qu’une compilation auto-signée ou ad hoc ne peut pas faire.** Une compilation locale ne requiert pas de certificat Developer ID payant, mais les fonctions qui reposent sur des profils de provisionnement délivrés par Apple sont limitées :

- **Network Guard** (l’extension système derrière la coupure d’Internet et la limitation de débit du Trafic des apps) n’est intégrée que si des profils Developer ID valides existent. Sinon, la compilation le signale et le Trafic des apps fonctionne en simple surveillance. Voir [docs/NETWORK_GUARD.md](../../docs/NETWORK_GUARD.md).
- **Secure Shelf** conserve la clé de la chambre forte dans un groupe d’accès au trousseau signé. Sans identité de signature adaptée ni profil de provisionnement Mac, la chambre forte est indisponible (le script de debug produit tout de même une app fonctionnelle). Voir [docs/SECURE_SHELF.md](../../docs/SECURE_SHELF.md).

**API privées de macOS.** Certaines fonctions multimédia et d’écran verrouillé utilisent des frameworks privés : les informations de lecture passent par MediaRemote via le [mediaremote-adapter](../../Vendor/mediaremote-adapter/README.md) fourni, et le lecteur facultatif de l’écran verrouillé utilise SkyLight. Ce ne sont pas des API publiques (le lecteur de l’écran verrouillé est désactivé par défaut) et elles peuvent cesser de fonctionner après une mise à jour de macOS.

Autres vérifications pour le packaging et les versions :

```bash
python3 -m unittest discover -s scripts/tests
python3 scripts/extract_localizations.py --check
python3 scripts/check_localization_coverage.py
python3 scripts/check_localizations.py --strict
./scripts/build_app.sh
./scripts/build_dmg.sh
./scripts/release_check.sh
```

`release_check.sh` exécute les tests et les contrôles de localisation, compile l’app et le DMG, puis valide le packaging et les signatures. Il ne notarise pas à lui seul ; les autorisations et le comportement sur matériel réel exigent toujours une validation manuelle.

</details>

<details>
<summary><b>Sous le capot</b></summary>
<br />

| Module | Rôle |
| :--- | :--- |
| **MacMaxxingApp** | Coquille de l’app, fenêtres, tableau de bord et services système |
| **MacMaxxingCore** | Réglages, modèles, disposition, catalogue, localisation et validation des paquets |
| **MacMaxxingWidgetFoundation** | Surfaces de cartes, typographie et règles d’interaction partagées |
| **MacMaxxingWidgets + modules** | Widgets énergie, médias, historique, système, officiels, commandes et données adaptatives |
| **SonyHeadphonesKit** | Intégration Bluetooth/protocole pour les casques Sony compatibles |

Les paquets `.mxwidget` facultatifs déclarent identité, tailles, sources et capacités. L’app valide le manifeste et produit elle-même le rendu — un manifeste n’exécute jamais de code Swift arbitraire ni de code dynamique. Voir le [Widget SDK](../../docs/WIDGET_SDK.md), les [règles produit](../../docs/PRODUCT_RULES.md) et la [norme de design des widgets](../../docs/WIDGET_DESIGN_STANDARD.md).

```text
Sources/     Swift modules
Tests/       Core, widget, app and Sony tests
Resources/   App metadata, icons and permissions
scripts/     Build, package, signing and QA helpers
docs/        Product, SDK, localization and QA guides
```

</details>

<details>
<summary><b>Assistance et dépannage</b></summary>
<br />

- **Un widget est vide ?** Vérifiez **Réglages → Autorisations**, la configuration du fournisseur et la compatibilité matérielle.
- **Le raccourci ne répond pas ?** Une autre app utilise peut-être **Control + Option + Espace** — ouvrez les commandes depuis le menu.
- **Signaler un bug ?** Indiquez les versions de l’app et de macOS, le modèle de Mac, la configuration écran/encoche, les étapes de reproduction et une capture sans contenu privé.

[Signaler un bug](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=bug_report.md) · [Proposer une fonction](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=feature_request.md) · [Politique de sécurité](../../SECURITY.md)

Ne publiez jamais de mots de passe, jetons de session, historique privé du presse-papiers ou fichiers sensibles dans une issue. Signalez les problèmes de sécurité en privé, comme indiqué dans [SECURITY.md](../../SECURITY.md).

</details>

## Contribuer

Ouvrez une issue ou une pull request ciblée qui décrit le problème du point de vue de l’utilisateur. Les contributions à l’app sont acceptées sous la licence du projet, la GPLv3 ; les paquets de widgets de `Catalog/` ([Catalog/LICENSE](../../Catalog/LICENSE)) sont sous licence MIT. Gardez les changements petits, ajoutez des tests de régression pour tout changement de comportement et rendez toutes les tailles de widget prises en charge (y compris 2×3 et 2×4) lorsque vous modifiez leur apparence. Lancez les tests et vérifications de localisation pertinents avant d’ouvrir une PR.

Voir [CONTRIBUTING.md](../../CONTRIBUTING.md), les [standards d’ingénierie](../../docs/ENGINEERING_STANDARDS.md), la [liste QA](../../docs/QA_CHECKLIST.md) et le [modèle de PR](../../.github/PULL_REQUEST_TEMPLATE.md).

## Documentation

[Notes de version](../../docs/releases/2.0.3.md) · [Confidentialité](../../PRIVACY.md) · [Secure Shelf](../../docs/SECURE_SHELF.md) · [Widget SDK](../../docs/WIDGET_SDK.md) · [Outils de productivité](../../docs/PRODUCTIVITY_TOOLS.md) · [Localisation](../../docs/LOCALIZATION.md) · [Feuille de route](../../ROADMAP.md)

## Licence

MacMaxxing est publié sous la [licence publique générale GNU v3.0](../../LICENSE) (GPL-3.0-only). Vous pouvez l’utiliser, l’étudier, le partager et le modifier ; si vous distribuez des versions modifiées, elles doivent aussi être publiées sous GPLv3 avec leur code source. Les composants tiers conservent leurs propres conditions ; Sparkle, MediaRemote Adapter, l’intégration OpenUsage et les outils facultatifs yt-dlp/FFmpeg sont listés dans [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md). Les paquets de widgets du catalogue sont sous licence MIT afin que les auteurs de widgets puissent choisir librement. Les noms de produits et logos des fournisseurs appartiennent à leurs propriétaires ; aucune affiliation n’est sous-entendue.

<br />

<div align="center">

<img src="../../Resources/MacMaxxingIcon.png" width="40" alt="" />

<sub>Pour les petits gestes qui rendent vos journées sur Mac meilleures.<br /><a href="https://macmaxxing.appnor.io/">macmaxxing.appnor.io</a></sub>

</div>
