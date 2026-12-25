<div align="center">

# Toolbar

**Tout ce que je regarde dans la journée, dans une languette de verre au bord de l'écran.**

Limites Claude · Gmail · Calendrier · Météo · Webradios et enceintes KEF · Presse-papiers · Notes · Tâches

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-natif-0A84FF)
![Aucune dépendance](https://img.shields.io/badge/d%C3%A9pendances-aucune-success)

<img src="docs/images/hero.png" alt="La languette Toolbar ouverte sur Claude, la musique et le calendrier" width="900">

</div>

## L'idée

Une app macOS native, discrète, qui vit sur le bord droit de l'écran. On la survole, elle se déploie. On s'éloigne, elle se replie. Pas de fenêtre à ranger, pas de focus volé, et presque rien au compteur du processeur au repos.

La barre de menus affiche en permanence ce qui compte le plus : le morceau en cours et l'état des limites Claude.

<p align="center"><img src="docs/images/barre-de-menus.png" alt="Barre de menus : photo de l'artiste, titre en cours et limites Claude" width="520"></p>

## Ce qu'elle fait

| | |
|---|---|
| ✳️ **Claude** | Limites d'abonnement 5 heures et 7 jours, part des tokens Claude Code par modèle, alerte avant d'atteindre la limite. |
| ✉️ **Gmail** | Nombre de non-lus et les 5 derniers messages. Un clic ouvre la conversation dans le bon compte. |
| 📅 **Calendrier** | Événement en cours, les suivants, bouton « Rejoindre » pour les visios. La languette s'ouvre seule 5 minutes avant une réunion. |
| 🌤️ **Météo** | Conditions actuelles, prochaines heures et trois jours, via Open-Meteo. |
| 🎵 **Musique** | Webradios sur le Mac ou sur des enceintes KEF LS50 Wireless II, titre en cours, photo de l'artiste, envoi des écoutes à Last.fm. |
| 📋 **Presse-papiers** | Les 20 dernières copies, texte, images et fichiers. Les mots de passe copiés depuis un gestionnaire sont ignorés. |
| 📝 **Notes** | Des notes de texte brut, rapides, façon Tot, chiffrées sur le disque. |
| ✅ **Tâches** | La liste Rappels d'Apple, ou une liste propre à Toolbar. |
| 🔄 **Synchro** | Notes, tâches et réglages partagés entre vos Macs par iCloud Drive, chiffrés de bout en bout par une phrase secrète. |

<p align="center">
  <img src="docs/images/google-meteo.png" alt="Volets Gmail et Météo" width="440">
  <img src="docs/images/notes-taches.png" alt="Volets Notes et Tâches" width="440">
</p>
<p align="center">
  <img src="docs/images/presse-papiers-rappel.png" alt="Presse-papiers et rappel avant une réunion" width="440">
  <img src="docs/images/kef.png" alt="Commandes des enceintes KEF" width="300">
</p>

<sub>Captures générées par les tests avec des données fictives. Le flou du verre Liquid Glass, composé par macOS, n'y apparaît pas.</sub>

## Vie privée

- **Aucun serveur.** Toolbar parle directement à Google, Open-Meteo, Last.fm et à vos enceintes. Rien ne transite ailleurs.
- **Lecture seule côté Google** : en-têtes des mails (jamais leur contenu) et événements de l'agenda.
- **Limites Claude** lues par la commande `claude` elle-même, sans jamais toucher aux jetons de Claude Code.
- **Identifiants dans le Trousseau**, notes chiffrées en AES-GCM, synchronisation chiffrée avant de quitter le Mac.
- **Vos propres clés** : chacun crée son client Google et sa clé Last.fm. Le dépôt n'en contient aucune.

## Installer

Prérequis : macOS 15 ou plus, Xcode 26 ou plus, et [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/WedooitScom/toolbar.git
cd toolbar
scripts/install.sh
```

Le script compile l'app, l'installe dans `/Applications` et la lance. Ensuite, tout se règle dans l'app :

- **Gmail et Calendrier** : créez vos identifiants Google en suivant [docs/GOOGLE_SETUP.md](docs/GOOGLE_SETUP.md).
- **Last.fm** : créez une clé sur [last.fm/api](https://www.last.fm/api/account/create), puis collez-la dans les réglages.
- **Enceintes KEF** : indiquez leur adresse IP dans les réglages de la musique.
- **Signature stable** (facultatif) : copiez `Config/Local.xcconfig.example` en `Config/Local.xcconfig` avec votre équipe Apple, pour éviter une demande d'accès au Trousseau à chaque compilation.

## Sous le capot

SwiftUI et AppKit, Swift 6 en concurrence stricte, sans aucune dépendance externe. Panneaux `NSPanel` non activants, Liquid Glass avec repli sur les matériaux classiques, EventKit, CryptoKit, plus de 190 tests.

Architecture, sources de données, fichiers conservés et détails de la synchronisation : [docs/TECHNIQUE.md](docs/TECHNIQUE.md).

---

<sub>Projet personnel, construit avec <a href="https://claude.com/claude-code">Claude Code</a>.</sub>
