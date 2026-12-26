# Connecter Gmail et Google Calendar

Google exige que vous créiez vos propres identifiants. C'est gratuit. Toolbar demande deux autorisations en lecture seule :

| Autorisation | Donne accès à | Ne donne pas accès à |
|---|---|---|
| `gmail.metadata` | Libellés, compteurs et en-têtes (objet, expéditeur), adresse du compte | Corps des messages |
| `calendar.events.readonly` | Événements de vos agendas | Toute modification |

La console Google peut s'afficher en français ; les libellés ci-dessous sont ceux de la documentation en anglais.

## Choisir le mode

| | A. Personal (conseillé) | B. External, Testing | C. External, In production |
|---|---|---|---|
| Qui peut se connecter | Uniquement le compte qui crée le projet | Les utilisateurs test déclarés | Tout compte Google, 100 au maximum |
| Reconnexion tous les 7 jours | Non | **Oui** | Non |
| Écran « application non validée » | Non | Possible | Oui |

Le mode A convient si vous créez le projet avec le compte Gmail à afficher. Il est définitif pour un projet : pour en changer, il faut créer un autre projet.

## Option A : mode Personal

1. Connectez-vous à la console avec le compte Gmail à afficher.
2. Ouvrez la [page de configuration Personal](https://console.cloud.google.com/auth/overview/personal).
3. Laissez Google créer un projet, ou choisissez « Create a new project ».
4. Sous « Select an Application type », choisissez **Desktop app**.
5. Acceptez les conditions, puis cliquez sur **Continue**.
6. Copiez le **Client ID** et le **Client secret**. Le secret complet n'est plus affiché ensuite.
7. Passez à « Activer les deux API ».

## Option B : External en mode Testing

1. [Créez un projet](https://console.cloud.google.com/projectcreate) et vérifiez qu'il est sélectionné en haut de la console.
2. Ouvrez [Branding](https://console.cloud.google.com/auth/branding) et cliquez sur **Get Started**.
3. Renseignez le nom de l'app (« Toolbar ») et votre adresse, choisissez **External** sous « Audience », indiquez une adresse de contact, acceptez la politique, puis **Create**.
4. Ouvrez [Audience](https://console.cloud.google.com/auth/audience). Sous « Test users », cliquez sur **Add users**, ajoutez le compte Gmail à afficher, puis **Save**.
5. Facultatif : dans [Data Access](https://console.cloud.google.com/auth/scopes), cliquez sur **Add or Remove Scopes** et ajoutez les deux autorisations du tableau.
6. Ouvrez [Clients](https://console.cloud.google.com/auth/clients), cliquez sur **Create Client**, choisissez **Desktop app**, donnez un nom, puis **Create**.
7. Copiez le **Client ID** et le **Client secret**. Le secret complet n'est plus affiché ensuite.

**Conséquence du mode Testing :** l'autorisation expire sept jours après votre accord. Les jauges Gmail et Calendrier affichent alors « ! », et leur volet propose « Se reconnecter ».

## Option C : External en production, sans validation

Depuis l'option B, ouvrez [Audience](https://console.cloud.google.com/auth/audience) et cliquez sur **Publish app**, puis reconnectez-vous dans Toolbar pour obtenir un nouveau jeton.

- L'expiration à sept jours ne s'applique plus.
- `gmail.metadata` est une autorisation « restricted » : sans validation, Google affiche un avertissement au moment de l'accord. Ne poursuivez que parce qu'il s'agit de votre propre client.
- Le projet est limité à 100 utilisateurs au total. Google dispense de validation les apps de moins de 100 utilisateurs.
- N'importe quel compte peut techniquement demander l'accès : ne partagez pas vos identifiants.

## Activer les deux API

Avec le bon projet sélectionné, ouvrez chaque lien et cliquez sur **Enable** :

- [Gmail API](https://console.cloud.google.com/apis/enableflow;apiid=gmail.googleapis.com)
- [Google Calendar API](https://console.cloud.google.com/apis/enableflow;apiid=calendar-json.googleapis.com)

## Connecter Toolbar

1. Cliquez sur l'icône de Toolbar dans la barre de menus, puis sur **Réglages…**. L'engrenage en bas de la languette ouvre la même fenêtre. Choisissez l'onglet **Comptes**.
2. Collez l'**ID client** et le **code secret**, puis cliquez sur **Enregistrer**. Ils sont stockés dans le Trousseau.
3. Cliquez sur **Se connecter**. Le navigateur s'ouvre ; vous avez trois minutes.
4. Choisissez votre compte et **cochez les deux autorisations**.
5. Quand la page confirme l'autorisation, survolez la languette au bord droit de l'écran : les jauges Gmail et Calendrier affichent vos données.

Si vous avez téléchargé le fichier JSON des identifiants, supprimez-le ensuite.

## En cas de problème

| Message | Solution |
|---|---|
| API non activée | Activez les deux API dans le projet du client, puis patientez quelques minutes |
| Accès refusé | Option A : utilisez le compte créateur. Option B : ajoutez le compte aux utilisateurs test |
| Autorisation manquante | Reconnectez-vous en cochant les deux cases |
| ID client ou code secret refusé | Vérifiez les valeurs et le type « Desktop app » |
| Session expirée | Reconnectez-vous. Un changement de mot de passe Google ou six mois sans utilisation ont le même effet |

Pour retirer l'accès : « Se déconnecter » dans Réglages > Comptes, ou la page [Connexions de votre compte Google](https://myaccount.google.com/connections).

## Sources officielles

Consultées le 19 décembre 2026 :

- [Types d'utilisateurs, mode Testing et expiration à 7 jours](https://support.google.com/cloud/answer/15549945)
- [Configuration rapide du mode Personal](https://support.google.com/cloud/answer/15544987#personal-mode-onboarding)
- [Expiration des refresh tokens](https://developers.google.com/identity/protocols/oauth2#expiration)
- [OAuth pour les apps de bureau](https://developers.google.com/identity/protocols/oauth2/native-app)
- [Écran de consentement](https://developers.google.com/workspace/guides/configure-oauth-consent) et [création du client](https://developers.google.com/workspace/guides/create-credentials)
- [Clients OAuth et codes secrets](https://support.google.com/cloud/answer/15549257)
- [Cas sans validation](https://support.google.com/cloud/answer/13464323) et [applications non validées](https://support.google.com/cloud/answer/7454865)
- [Autorisations Gmail](https://developers.google.com/workspace/gmail/api/auth/scopes) et [messages.list](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.messages/list)
- [Calendar events.list](https://developers.google.com/workspace/calendar/api/v3/reference/events/list)

## Non vérifié

Ce guide repose sur la documentation, sans création réelle de projet ni connexion. En particulier :

- la disponibilité du mode Personal pour votre compte, et son fonctionnement avec `gmail.metadata` (la documentation n'indique pas de restriction, hors comptes Google Workspace) ;
- les libellés exacts de la console, en anglais comme en français ;
- l'ordre de `messages.list` : Google ne le documente pas. Toolbar prend le premier résultat comme message le plus récent.
