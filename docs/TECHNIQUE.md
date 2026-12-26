# Toolbar : documentation technique

App macOS pour un usage personnel : une languette de verre au bord droit de l'écran principal et les limites Claude dans la barre de menus. Elle affiche :

- Claude : limites d'abonnement (5 heures, 7 jours) et part des tokens Claude Code par modèle ;
- ChatGPT : limites d'utilisation de Codex pour le forfait ChatGPT et part des tokens Codex par modèle, lues dans les journaux de Codex CLI ;
- Météo : conditions, prochaines heures et trois jours pour la ville choisie ;
- Gmail : nombre de messages non lus, puis les 5 derniers non lus (objet, expéditeur, heure) ; chaque ligne ouvre la conversation ;
- Calendrier : événement en cours et 5 prochains de l'agenda principal, avec leur lien et « Rejoindre » pour une visio ;
- Musique : webradios sur ce Mac ou sur les enceintes KEF LS50 Wireless II, morceau en cours, photo de l'artiste et envoi à Last.fm ;
- Presse-papiers : les 20 dernières copies (texte, images, fichiers), à recopier d'un clic ;
- Étagère : des fichiers posés au bord de l'écran, à reprendre dans une autre app ;
- Notes : des notes de texte brut, chiffrées, pour garder des choses sous la main (comme Tot) ;
- Tâches : la liste Rappels d'Apple, ou une liste propre à Toolbar.

Notes, tâches Toolbar et réglages peuvent être synchronisés entre vos Macs par iCloud Drive, chiffrés par une phrase secrète.

Elle prévient aussi quand une limite Claude ou Codex approche, et se déploie seule avant une réunion.

## Utiliser

- **Barre** (ligne lumineuse au bord droit, languette repliée) : la survoler un instant (60 ms) ou cliquer dessus déploie la languette. La zone de survol, invisible, est une bande de 6 points bien plus haute que la ligne (180, 260 ou 360 points selon la taille), plus la forme visible ; un bouton de souris enfoncé n'ouvre rien, pour laisser une barre de défilement tranquille. Trois formes : vague de verre (par défaut), languette, trait seul.
  - *Blanche* en temps normal ; *orange* quand la limite Claude (5 heures ou 7 jours, la plus haute) atteint le seuil des alertes, même sans notifications ; *bleue* de 15 minutes avant une réunion (délai réglable) à 5 minutes après son début. La réunion passe avant la limite. Vague et languette affichent aussi le pourcentage ou les minutes restantes. « Rejoindre » ou « Ignorer » éteint le bleu pour cet événement.
  - *Éclat au repos* : discret (trait gris de 3 points, sans halo), normal (par défaut : 4 points, blanc plein, halo doux) ou vif (4,5 points, bosse plus large, halo plus marqué). Il ne change que la ligne blanche, avec ou sans disque : les alertes gardent leur aspect, et leur halo reste le plus fort.
  - *Disque* : pochette du morceau en cours, ou photo de l'artiste si aucune pochette n'est trouvée, qui tourne tant que la musique joue sur le Mac ou la KEF (arrêté si « Réduire les animations » est actif).
  - Le pointeur sur le disque ouvre Musique ; ailleurs, Calendrier (bleu) ou Claude (orange) ; sans alerte, la languette seule.
- **Pastille** : la survoler ou cliquer dessus ouvre son volet. L'épingle le garde ouvert ; sinon tout se replie peu après la sortie du pointeur.
- **Musique** : le volet montre le morceau, puis la sortie « Ce Mac » ou « KEF » avec ses commandes. Par défaut, lancer une sortie arrête l'autre. Les touches média pilotent la radio du Mac.
- **Presse-papiers** : un clic sur une copie la remet dans le presse-papiers (« Copié »), puis ⌘V pour la coller : coller à votre place exigerait l'autorisation Accessibilité. Épingle, suppression, « Tout effacer » et pause dans le volet.
- **Étagère** : glisser des fichiers ou des dossiers sur le bord droit de l'écran (barre comprise) déploie aussitôt la languette sur l'Étagère, qui reste ouverte jusqu'à la fin du glisser ; on les dépose sur la pastille, sur le volet ou sur le bord lui-même. Le badge donne le nombre d'éléments. Chaque ligne montre l'icône du Finder, le nom et la taille (le type pour un dossier), ou « Introuvable » si le fichier a été déplacé, renommé ou supprimé depuis. Faire glisser une ligne vers une autre app y dépose le fichier ; ⌘-clic ou Maj-clic en choisit plusieurs, emportés ensemble. Vers le Finder, le fichier est copié, jamais déplacé. Double-clic ou « Ouvrir » l'ouvre ; loupe : « Afficher dans le Finder » ; « × » et « Tout retirer » le retirent de l'étagère sans toucher au fichier. Réglage « Retirer un élément après l’avoir déposé dans une autre app », désactivé par défaut.
- **Notes** : une pastille de couleur par note (cerclée : la note active, vide : note vide), « + » pour en créer. Cliquer dans le texte donne le clavier à la languette, qui reste ouverte tant que vous tapez ; Échap ou le repli le rend à l'app d'avant. Dans le texte : ⌘N nouvelle note, ⌘1 à ⌘9 pour changer de note, ⌘Z / ⇧⌘Z, ⌘V colle en texte brut. Clic droit ou appui long sur une pastille : vider ou supprimer (confirmation si la note n'est pas vide). En bas : « Copier tout », nombre de caractères, « Exporter en texte », supprimer. Enregistrement 0,5 s après la frappe et au repli. Aucune correction ni substitution automatique.
- **Tâches** : le champ du haut ajoute une tâche avec Entrée (la languette prend le clavier le temps de la saisie). Cocher la termine : elle reste un instant, puis passe dans « Terminées » (les 20 dernières, repliables). Échéance en rouge si elle est dépassée. Double-clic pour renommer, clic droit pour supprimer, glisser pour réordonner (liste Toolbar seulement : Rappels n'a pas d'ordre manuel accessible). L'accès à Rappels n'est demandé qu'au clic sur « Activer », dans le volet ou les réglages ; refusé, la liste Toolbar prend le relais.
- **Rappel avant réunion** : 5 minutes avant un événement (délai réglable), la languette s'ouvre sur le Calendrier sans prendre le focus, avec « Rejoindre » s'il y a une visio. Elle se replie après « Rejoindre » ou « Ignorer », sinon 5 minutes après le début.
- **Alertes de limite** : une notification quand la limite 5 h atteint 80 % (seuil réglable), une seule fois par fenêtre, puis une à sa réinitialisation. 7 jours : même logique, désactivée par défaut. Un clic sur la notification ouvre la languette sur Claude. Codex a ses deux interrupteurs (fenêtre de moins d'un jour, activée par défaut ; fenêtre plus longue, désactivée), avec le même seuil ; un clic ouvre ChatGPT. Ses limites n'étant connues qu'à l'usage de Codex, l'alerte part au premier relevé au-dessus du seuil.
- **Barre de menus** : « 5 h 49 % | 7 j 27 % », précédé de la photo et de « Artiste – Titre » pendant la lecture (désactivable), et menu pour afficher ou masquer la languette, actualiser, ouvrir les réglages ou quitter.
- **Langue** : français ou anglais. Réglages > Général > « Langue / Language » : « Système » suit les langues préférées du Mac (la première des deux qui y figure, sinon le français), « Français » ou « English » l’imposent à Toolbar seule. Le choix s’applique au lancement : « Relancer maintenant » quitte l’app, qui se rouvre une fois ses notes enregistrées. Textes, menus, notifications et formats de date suivent la langue ; les dates gardent la région du Mac. Choix propre à chaque Mac (`AppleLanguages` dans les préférences de l’app), jamais synchronisé.
- **Réglages**, en six onglets ; l'engrenage et le menu rouvrent le dernier affiché :
  - Général : ouverture de session, langue, transparence et couleur du verre, chemin de `claude` ;
  - Barre : forme, taille, éclat au repos, disque, orange, bleu et son avance (« Passer au bleu ») ;
  - Alertes : limites Claude et Codex, notifications, rappel avant réunion (« Ouvrir la languette ») ;
  - Volets : tâches, ville, presse-papiers, étagère ;
  - Musique : barre de menus, sorties, adresse de l'enceinte, radios favorites, Last.fm ;
  - Comptes : client et compte Google, synchronisation.

L'anneau de Claude est la part utilisée de la limite de 5 heures : vert, ambre dès 70 %, rouge dès 90 %. Celui de ChatGPT, la fenêtre Codex la plus courte (5 heures, ou 7 jours si le forfait n'a que celle-là) ; « — » si elle s'est réinitialisée depuis le dernier usage de Codex. Dans le volet, le pourcentage d'un modèle est sa part des tokens entrée + sortie de la période, pas une limite. « ! » sous une pastille signale une action à faire, décrite dans le volet.

## Compiler et lancer

Prérequis : macOS 15 ou plus, Xcode, et [XcodeGen](https://github.com/yonaskolb/XcodeGen) si `project.yml` change.

```sh
xcodegen generate   # après une modification de project.yml ou l'ajout d'un fichier
xcodebuild -project Toolbar.xcodeproj -scheme Toolbar -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
open build/Build/Products/Release/Toolbar.app
```

Pour installer l'app et pouvoir la lancer à l'ouverture de session :

```sh
scripts/install.sh
```

Le script compile en Release, remplace `/Applications/Toolbar.app` et relance l'app. Il refuse de remplacer une autre app du même nom. Réglages, favoris et Trousseau sont conservés. « Lancer à l'ouverture de session » se trouve dans Réglages > Général ; l'option est désactivée au départ et doit être activée depuis la version installée.

Par défaut, l'app est signée ad hoc. Pour une signature stable, qui évite une demande d'accès au Trousseau à chaque recompilation, copiez `Config/Local.xcconfig.example` en `Config/Local.xcconfig` et indiquez votre certificat et votre équipe. Ce fichier n'est pas versionné.

Pour Gmail et Calendrier, suivre [docs/GOOGLE_SETUP.md](GOOGLE_SETUP.md).

Pour Last.fm : créer une clé sur <https://www.last.fm/api/account/create>, saisir la clé et le secret dans Réglages > Musique, cliquer sur « Enregistrer » puis « Se connecter », et autoriser l'app dans le navigateur.

## Tests

```sh
xcodebuild -project Toolbar.xcodeproj -scheme Toolbar -destination 'platform=macOS,arch=arm64' test
```

Les tests du presse-papiers utilisent un presse-papiers nommé, propre à chaque test : le presse-papiers général n'est ni lu ni modifié. Les notifications passent par un centre simulé : aucune n'est envoyée. Notes et synchronisation utilisent un dossier temporaire (à la place d'iCloud Drive) et un Trousseau en mémoire ; les tâches, un faux magasin Rappels : aucune demande d'accès.

Sept vérifications sont ignorées par défaut et s'activent par une variable d'environnement placée devant la commande :

- `TEST_RUNNER_PANEL_SNAPSHOT_DIR=<dossier>` : états de la languette en PNG, avec des données fictives. Le verre natif, composé par macOS, n'y figure pas : un flou de repli le remplace. `planche-…@1x.png` et `@2x.png` montrent les trois éclats de la barre et l'alerte à taille réelle, sur quatre fonds. Avec `TEST_RUNNER_PANEL_SNAPSHOT_LANGUAGE=en` en plus, les captures sont en anglais, avec les textes de l'app compilée en Debug ; à lancer seul (`-only-testing:'ToolbarTests/renderTab(scenario:variant:)'`) ;
- `TEST_RUNNER_SETTINGS_SNAPSHOT_DIR=<dossier>` : chaque onglet des réglages en PNG, avec des données fictives, à la taille d'ouverture puis en entier ; en anglais avec la même variable de langue, à lancer seul (`-only-testing:ToolbarTests/SettingsTests`) ;
- `TEST_RUNNER_SHOWCASE_DIR=<dossier>` : images de la page GitHub, avec des données fictives. `scripts/showcase.sh` (ffmpeg requis) les rend, assemble `barre.gif`, retire les métadonnées et remplace celles de `docs/images`, sauf `barre-de-menus.png`. À lancer seul (`-only-testing`, voir le script) : le fuseau horaire du processus est changé pour qu'il y soit toujours 10:25 ;
- `TEST_RUNNER_EDGE_WINDOW_CHECK=1` : vraies fenêtres de la barre, affichées moins d'une seconde ; macOS doit envoyer le pointeur à la bande et à la forme, et à rien d'autre. Aucun clic ;
- `TEST_RUNNER_TOKEN_LOG_ROOT=<dossier>` : compteurs et durées de lecture sur un dossier de logs ;
- `TEST_RUNNER_REAL_RADIO_CHECK=1` : vrais flux des trois radios, à volume 0, pendant quelques secondes ;
- `TEST_RUNNER_LOCAL_STREAM=<adresse>` : reprise après coupure, sur un flux de test coupé par son serveur.

## Comptage des tokens

- Sources : `~/.claude/projects` et `~/.config/claude/projects`, sous-agents compris.
- Le chiffre principal est entrée + sortie. Le cache (écrit, lu) est affiché à part.
- Une réponse écrite sur plusieurs lignes compte une seule fois, avec le maximum de chaque compteur.
- Les jours suivent le fuseau horaire du Mac. « 7 jours » et « 30 jours » incluent aujourd'hui.

## ChatGPT (Codex CLI)

- Source : les journaux de Codex CLI, `~/.codex/sessions/AAAA/MM/JJ/rollout-*.jsonl` (et `~/.codex/archived_sessions` s'il existe), en lecture seule. Rien n'est écrit dans `~/.codex`. Codex utilisé avec un compte ChatGPT y inscrit les limites que le service lui renvoie.
- Seules deux sortes de lignes sont décodées : `turn_context` (le modèle) et l'événement `token_count` (compteurs cumulés, limites, forfait, horodatage). Une ligne est d'abord filtrée par octets sur `"type":"token_count"` ou `"type":"turn_context"`, et ignorée au-delà de 64 Ko : les messages ne sont jamais décodés ni gardés.
- Limites : celles du `token_count` le plus récent, toutes sessions confondues (`limit_id` « codex » ou absent). Chaque fenêtre (`primary`, `secondary`, chacune facultative) est nommée d'après `window_minutes` (300 : « 5 heures », 10080 : « 7 jours »). Après `resets_at`, la fenêtre s'affiche « Réinitialisée », sans pourcentage, jusqu'au prochain usage de Codex. « Via Codex CLI, mis à jour il y a … » donne l'âge du dernier événement lu.
- Tokens : `total_token_usage` est cumulatif par session ; chaque événement compte sa différence avec le précédent, attribuée au modèle du dernier `turn_context` et datée de l'événement. Un doublon ne compte donc pas. Entrée = `input_tokens` − `cached_input_tokens` ; le cache lu est affiché à part ; la sortie comprend le raisonnement. Mêmes périodes que Claude.
- Relecture toutes les 60 secondes : seuls les fichiers dont la taille ou la date a changé sont relus, à partir de la dernière ligne lue. Le cache est en mémoire : au lancement, tous les journaux sont relus une fois.
- Sans dossier `~/.codex/sessions` : le volet le dit, sans chiffres.

## Sources des autres données

- **Limites Claude** : l'app lance `claude -p "/usage"`, qui ne consomme aucun token, toutes les 5 minutes (2 minutes au-dessus de 70 %) et à l'ouverture de la languette. Elle ne lit jamais les identifiants de Claude Code. Un format inconnu donne « Donnée non disponible », et un pourcentage disparaît dès que sa limite est réinitialisée.
- **Météo** : [Open-Meteo](https://open-meteo.com/) (CC BY 4.0, usage non commercial), toutes les 20 minutes. Seules la recherche de ville et les coordonnées de la ville choisie, arrondies à 1 km environ, sont envoyées.
- **Gmail et Calendrier** : lecture seule, toutes les 60 secondes et à l'ouverture de la languette si les données ont plus de 30 secondes. Les liens ciblent le compte connecté ; son adresse reste en mémoire, et sans elle aucun lien Google n'est proposé. Seules des adresses HTTPS sont ouvertes, et le site d'une visio est affiché s'il n'appartient pas à Google.
- **Notifications** : l'autorisation n'est demandée qu'en activant une alerte dans les réglages. Refusée, elle se rétablit dans Réglages Système > Notifications ; le bouton des réglages y mène.
- **Rappels** : à partir des événements horaires de l'agenda principal (ni journées entières, ni annulés, ni déclinés), option « Seulement les événements avec visio ». Une minuterie attend l'instant du prochain rappel, recalculée à chaque lecture de l'agenda, au réveil et au changement d'heure ou de fuseau. Un événement n'est rappelé qu'une fois, sauf s'il est déplacé. Languette masquée : une notification à la place, si elles sont autorisées.
- **Presse-papiers** : son compteur de changements est lu toutes les 0,5 seconde, sur une file à faible priorité ; le contenu n'est lu qu'après un changement. Jamais enregistrés : les contenus marqués confidentiels, éphémères ou automatiques (conventions nspasteboard.org, 1Password), les copies faites dans 1Password, Bitwarden, Dashlane, KeePassXC, Mots de passe ou Trousseau d'accès, celles des apps exclues dans les réglages et celles de Toolbar. Au-delà de 100 Ko de texte ou 5 Mo d'image, une copie est ignorée. Une copie identique remonte en tête.
- **Étagère** : languette repliée, seuls les glisser des autres apps sont observés (moniteur global de `leftMouseDragged` et `leftMouseUp`, sans autorisation Accessibilité). Un glisser est reconnu au changement du compteur du presse-papiers de glisser, dont seuls les types sont lus ; s'il annonce des fichiers, une bande de dépôt imperceptible, de 14 points de large et haute comme la languette déployée, apparaît au bord droit jusqu'au relâchement. Les adresses ne sont lues qu'au dépôt. Un élément déjà présent remonte en tête au lieu d'être doublé. L'état des fichiers est relu à l'ouverture du volet, après un dépôt et après un glisser.
- **KEF** : API HTTP locale de l'enceinte, `192.168.68.77` par défaut. Languette ouverte, elle est interrogée toutes les 30 secondes, ou 2 secondes quand ses commandes sont affichées. Languette repliée : toutes les 15 secondes si elle joue et que ses écoutes vont à Last.fm, toutes les 5 minutes si elle ne joue pas ; sans cet envoi, toutes les 2 minutes tant qu'elle joue et que le badge est actif, sinon jamais. Avec le disque de la barre (activé par défaut) et la languette affichée : toutes les 15 secondes si elle joue, toutes les 60 secondes sinon ; le délai le plus court l'emporte. Ce suivi pour le disque n'a lieu que si une adresse est saisie dans les réglages ou si l'enceinte a déjà répondu sur ce Mac (`kefSeen`, propre à chaque Mac) : un Mac sans enceinte n'interroge pas l'adresse par défaut. Le volume est plafonné à 70. macOS demande l'accès au réseau local à la première utilisation.
- **Titres des radios** : service Radioplayer pour Classic 21 et bel RTL Génération 80 90, page « C'était quoi ce titre » de RFM. Ces services publics ne sont pas documentés et peuvent changer ; en cas d'échec, seul le nom de la radio s'affiche. Environ une requête par morceau. Pour les autres radios, le texte du flux sert si un catalogue confirme le morceau.
- **Photo, pochette, album, année** : Deezer, puis iTunes. La pochette est chargée après la photo, sans la retarder. Seuls l'artiste et le titre sont envoyés. Le titre est comparé sans tenir compte des espaces (« ROCK IT » = « Rockit »), l'artiste à l'identique ; si la recherche exacte de Deezer ne donne rien, une seule recherche libre la suit, avec le même contrôle. Sans correspondance : les initiales.
- **Recherche de radios** : annuaire de l'enceinte et [Radio Browser](https://www.radio-browser.info/), flux HTTPS seulement.
- **Last.fm** : un morceau de plus de 30 secondes est envoyé après la moitié de sa durée ou 4 minutes d'écoute réelle. Durée inconnue : 4 minutes, ou 90 secondes si le début et la fin ont été entendus. Hors ligne, les écoutes attendent sur le disque, 14 jours au plus.

## Limites

- Les tokens par modèle ne comptent que Claude Code sur ce Mac. Les limites couvrent tout l'abonnement.
- ChatGPT : seul l'usage de Codex CLI sur ce Mac est compté, pas celui de chatgpt.com ni des apps. Les limites sont celles de Codex, pas celles des conversations ChatGPT, et ne changent qu'à l'usage de Codex. Le format des journaux n'est pas documenté et peut changer ; une session reprise dans un nouveau fichier qui recopierait ses compteurs serait comptée deux fois.
- « Tout » se limite aux logs encore présents : Claude Code supprime les plus anciens.
- Les tokens, Gmail et Calendrier se mettent à jour environ toutes les 60 secondes.
- Le verre natif exige macOS 26 ; de macOS 15 à 25, un flou classique le remplace. « Réduire la transparence » donne un fond presque opaque.
- Une écoute lancée sur la KEF peut n'être remarquée qu'après une minute si la languette reste repliée, 5 minutes si le disque de la barre est désactivé.
- Barre : sur les 6 points du bord droit et la hauteur de la bande de survol, les clics vont à Toolbar et non à l'app dessous. L'orange suit la dernière lecture des limites, donc avec quelques minutes de retard au plus ; le bleu, la dernière lecture de l'agenda.
- Pendant une émission ou une publicité, aucun titre n'est publié.
- Les radios se cherchent dans les réglages : la languette ne prend le clavier que pour écrire une note ou une tâche.
- Échap ne replie pas la languette : écouter le clavier sans prendre le focus exigerait l'autorisation Accessibilité.
- L'app d'origine d'une copie est celle qui était au premier plan : une copie faite par une app en arrière-plan lui est attribuée à tort, et n'est exclue que si l'app au premier plan l'est.
- Une sauvegarde Time Machine des notes restaurée sur un autre Mac est illisible : la clé reste dans le Trousseau de ce Mac. Pour garder une copie lisible, utilisez « Exporter en texte » (fichier en clair, à protéger vous-même), ou la synchronisation.
- Sans compte développeur payant, ni CloudKit ni entitlement iCloud : la synchronisation passe par un fichier d'iCloud Drive. Elle suit le rythme d'iCloud Drive, de quelques secondes à quelques minutes.
- Last.fm : sur une même KEF suivie par deux Macs, l'annonce « en cours » peut partir des deux avant que le fichier synchronisé n'arrive ; l'écoute, elle, n'est envoyée qu'une fois.
- Étagère : seul le chemin est gardé. Un fichier déplacé ou renommé n'est pas suivi : il s'affiche « Introuvable », et revient s'il est remis à sa place. L'app qui reçoit un fichier choisit de le copier ou d'y faire un lien ; Toolbar n'autorise jamais le déplacement. Icône du Finder, sans vignette QuickLook.
- Seul l'agenda principal est lu. Les événements déclinés et les lieux de travail sont ignorés.

## Données conservées

- `~/Library/Application Support/com.nicolasdeloyer.toolbar/token-cache.json` : compteurs, modèles, horodatages et empreintes d'identifiants. Aucun contenu de conversation ni nom de projet. Le fichier peut être supprimé sans risque.
- `~/Library/Caches/com.nicolasdeloyer.toolbar/claude-usage` : dossier vide, d'où `claude` est lancé.
- Préférences de l'app : langue (`AppleLanguages`, absente pour « Système »), apparence, ville, adresse de l'enceinte, radios favorites, musique, interrupteurs Last.fm, dernier onglet des réglages (`settingsTab`).
- `~/Library/Application Support/com.nicolasdeloyer.toolbar/lastfm-queue.json` : écoutes pas encore acceptées par Last.fm. Le fichier n'existe que si la file n'est pas vide.
- Préférences : réglages des alertes et des rappels, fenêtre de la dernière alerte de limite, clés « identifiant|début » des rappels montrés et des réunions ignorées ou rejointes (`bar.dismissed`) depuis un jour, apps exclues du presse-papiers.
- `~/Library/Application Support/com.nicolasdeloyer.toolbar/shelf.json` : chemins et dates de dépôt des éléments de l'étagère, jamais leur contenu, 0600. Le fichier n'existe que si l'étagère n'est pas vide. Préférences : « Retirer après dépôt » (`shelf.removeAfterDrop`).
- Historique du presse-papiers : en mémoire seulement par défaut. Avec « Conserver après redémarrage » : `~/Library/Application Support/com.nicolasdeloyer.toolbar/clipboard/history.json`, lisible par vous seul (0600, dossier 0700), protégé quand le Mac est verrouillé. Désactiver l'option efface le dossier.
- Trousseau, élément « Toolbar – Google » : ID client, code secret et jeton de renouvellement Google.
- Trousseau, élément « Toolbar – Last.fm » : clé API, secret et session.
- `~/Library/Application Support/com.nicolasdeloyer.toolbar/notes/notes.sealed` : notes et tâches de la liste Toolbar, chiffrées (AES-GCM, CryptoKit), 0600 dans un dossier 0700, écriture atomique. Clé de 256 bits dans le Trousseau, élément « Toolbar – Notes », propre à ce Mac (non synchronisé, accessible Mac déverrouillé). Si la clé manque ou si le fichier est illisible, il n'est jamais remplacé : le volet affiche l'erreur.
- Trousseau, élément « Toolbar – Synchronisation » : clé dérivée de la phrase secrète (la phrase elle-même n'est jamais enregistrée), propre à ce Mac.
- `~/Library/Application Support/com.nicolasdeloyer.toolbar/sync-state.json` : dates et empreintes de la dernière synchronisation, aucun contenu.

## Synchronisation entre Macs

Désactivée par défaut. Réglages > Comptes > Synchronisation : phrase secrète tapée deux fois, 12 caractères au moins. **Perdue, elle rend les fichiers synchronisés illisibles : aucune récupération.**

- Fichiers : `~/Library/Mobile Documents/com~apple~CloudDocs/Toolbar/notes.toolbar` (notes et tâches Toolbar) et `settings.toolbar` (réglages et connexions). En-tête « TBSY », version, itérations et sel de 16 octets, puis AES-GCM avec l'en-tête authentifié. Clé : PBKDF2-HMAC-SHA256, 600 000 itérations.
- Mauvaise phrase, fichier abîmé ou écrit par une version plus récente : message, rien n'est remplacé.
- Lectures et écritures coordonnées (NSFileCoordinator), écriture atomique. Un fichier pas encore téléchargé est demandé à iCloud (« En attente d'iCloud ») ; les versions en conflit créées par iCloud sont fusionnées puis résolues. Changements distants signalés par un NSFilePresenter, et relus à l'ouverture du volet Notes et au réveil : pas de sondage.
- Fusion des notes et tâches fiche par fiche : changée d'un seul côté, elle gagne, quelle que soit l'heure des horloges ; des deux côtés, la plus récente gagne et, pour une note, l'autre texte devient une copie « conflit ». Une suppression est gardée 30 jours. Une note en cours de saisie n'est pas remplacée : le changement distant est fusionné à la fin de la frappe.
- Réglages : le dernier modifié gagne, réglage par réglage. Un Mac qui active la synchronisation adopte les réglages déjà partagés.
- « Changer la phrase secrète » rechiffre les deux fichiers ; les autres Macs demandent la nouvelle. « Arrêter » garde tout sur ce Mac et laisse le fichier d'iCloud intact.

| Synchronisé | Propre à chaque Mac |
| --- | --- |
| Notes, liste de tâches Toolbar | Langue, sortie audio choisie, sortie exclusive, volume du Mac, adresse de l'enceinte |
| Radios favorites, badge musique, interrupteurs Last.fm | Ouverture de session |
| Transparence et couleur du verre, barre (forme, taille, éclat, disque, orange, bleu et délai), ville météo | Autorisation de notifier, réunions ignorées |
| Seuils et interrupteurs des alertes (Claude et Codex), rappels de réunion | Historique du presse-papiers, conservation et pause |
| Apps exclues du presse-papiers | File d'envoi Last.fm, étagère et son réglage |
| Connexion Google (ID client, secret, jeton) | Accès à Rappels, liste Rappels et source des tâches |
| Connexion Last.fm (clé, secret, session) | Chemin de `claude`, affichage de la languette, dernier onglet des réglages |

Les connexions reçues sont rangées dans le Trousseau du Mac, sans reconnexion. Se déconnecter sur un Mac déconnecte tous les autres (une confirmation le rappelle). Un jeton révoqué ou expiré se traite comme d'habitude : « Se reconnecter ».

Last.fm : chaque écoute n'est envoyée que par un Mac. Le Mac qui joue la radio l'envoie seul, puisque sa file est locale. Pour la KEF, suivie par tous les Macs, chacun inscrit dans `settings.toolbar` l'heure à laquelle il a annoncé le morceau « en cours » ; un Mac qui voit une annonce d'un autre Mac datant de moins de 2 minutes s'abstient, et à la fin du morceau seul le premier à l'avoir annoncé l'envoie.

## Installer sur un autre Mac

1. Sur ce Mac : `scripts/export.sh` crée `build/Toolbar.zip` (Release signé « Apple Development »).
2. Copiez l'archive sur l'autre Mac, décompressez-la et placez `Toolbar.app` dans Applications.
3. Premier lancement : l'app n'est pas notarisée, Gatekeeper la bloque (`spctl` la dit « rejected »). Ouvrez-la une fois, puis Réglages Système > Confidentialité et sécurité > « Ouvrir quand même », et confirmez.
4. Réglages > Comptes > Synchronisation : la même phrase secrète. Notes, réglages et connexions Google et Last.fm arrivent ; sans synchronisation, reconnectez Google et Last.fm à la main.
5. Rappels et notifications : à autoriser sur ce Mac aussi, s'il y a lieu.

## Organisation

- `Sources/Tokens`, `Sources/Limits`, `Sources/Codex`, `Sources/Weather`, `Sources/Google` : données, sans interface.
- `Sources/Audio` : radios et favoris ; `MacPlayer` ; `KefClient` et `SpeakerModel`, propres à l'enceinte.
- `Sources/Alerts` : notifications, alertes de limite et minuterie des rappels.
- `Sources/Clipboard` : historique, filtres et surveillance du presse-papiers.
- `Sources/Shelf` : étagère (`ShelfStore`), son fichier et la lecture des fichiers glissés.
- `Sources/Music` : `MusicModel` réunit les deux sorties ; titres, photos, mesure du temps d'écoute, touches média.
- `Sources/LastFM` : client, Trousseau, file d'attente et compte.
- `Sources/Notes` : notes chiffrées (`NotesVault`) et modèle du volet.
- `Sources/Tasks` : tâches, Rappels (EventKit) et liste Toolbar.
- `Sources/Sync` : chiffrement par phrase secrète, fusion, dossier iCloud Drive et moteur de synchronisation.
- `Sources/App` : modèle de l'app, menu et `PanelState`, l'ensemble des données affichées.
- `Sources/Tab` : languette. Contenu de la pile, contour (dessin et zone cliquable), interactions, fenêtres, bande de dépôt (`DropZone.swift`). Barre : réglages, état et géométrie sans fenêtre (`EdgeBar.swift`), limite, réunion et sa minuterie (`EdgeBarModel.swift`). Repliée, deux fenêtres reçoivent le pointeur : la bande, totalement transparente, où `ignoresMouseEvents` est posé à `false` (tout son rectangle répond) ; la forme, où il n'est jamais posé (macOS n'envoie alors le pointeur qu'aux pixels peints, ici à 1/255 d'opacité).
- `Sources/UI` : vues. `Theme.swift` regroupe dimensions, couleurs et typographie.
- `App/Localizable.xcstrings` : textes de l'interface, clés en français (langue de développement), traductions anglaises ; `App/InfoPlist.xcstrings` : demandes d'autorisation. Le code de `Sources` utilise `Text("…")` et `String(localized: "…")`, résolus dans l'app ; hors de l'app (tests), la clé française s'affiche. Un texte ajouté doit l'être aussi au catalogue : `LocalizationTests` vérifie que chaque clé a sa traduction.
