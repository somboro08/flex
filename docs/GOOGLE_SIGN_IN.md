# Connexion Google native (Android / iOS)

Flex utilise le sélecteur de comptes **natif** de Google. Aucune page web,
aucune redirection navigateur et aucun mot de passe supplémentaire : le plugin
`google_sign_in` ouvre le sélecteur Android, récupère un ID token, puis
l'application l'échange contre des JWT Flex via `POST /api/v1/auth/google`.

## 1. Créer les clients OAuth dans Google Cloud

Dans **Google Cloud Console → APIs & Services → Credentials** :

1. Configurer l'écran de consentement OAuth (nom de l'application, e-mail,
   politique de confidentialité).
2. Créer un client **Android** :
   - Nom du package : `com.example.flex` (valeur actuelle de `applicationId`).
   - Empreinte SHA-1 : voir la section suivante.
3. Créer un client **Web application**.
   - C'est ce client (et non le client Android) qui sert d'audience à l'ID
     token. Son identifiant va dans :
     - `GOOGLE_CLIENT_ID` côté backend ;
     - `GOOGLE_WEB_CLIENT_ID` côté Flutter.
   - **URLs de redirection : aucune n'est nécessaire** pour le flux natif.
     Google peut demander ce champ, mais il ne sert qu'aux flux web
     (`signInWithOAuth`). Laisser vide. Si la console refuse d'enregistrer,
     mettre `http://localhost` : cette URL ne sera jamais appelée par
     l'application Android.
   - Ne pas confondre avec un client « Android » : un client Android ne peut
     pas servir de `serverClientId` et ne produit pas d'ID token exploitable
     par le backend.
   - L'identifiant du client **Android** (celui affiché dans la console) n'est
     utilisé nulle part dans le code : Google le retrouve automatiquement via
     le package + SHA-1. Seul l'identifiant du client **Web** est renseigné
     dans `GOOGLE_CLIENT_ID` et `GOOGLE_WEB_CLIENT_ID`.
4. (iOS uniquement) Créer un client **iOS** et renseigner
   `GOOGLE_IOS_CLIENT_ID`.

> Le client Android et le client Web doivent être dans le **même projet**
> Google Cloud. Le client Android peut rester sans secret : le plugin utilise
> automatiquement le package et le SHA-1 pour authentifier l'application.

## 2. Empreintes SHA-1

Un client OAuth Android n'autorise que les APK dont le **package** et le
**SHA-1 de signature** sont enregistrés. Enregistrer **toutes** les clés qui
installent l'application :

| Build | SHA-1 | SHA-256 |
| --- | --- | --- |
| Debug local | `FA:42:07:ED:20:E0:4E:47:FC:9C:1C:F9:96:7F:FB:AA:19:67:FF:0D` | `F2:E2:C8:7E:C9:99:2D:40:81:12:8D:A4:F9:90:FE:55:48:51:2F:5C:5C:B4:FF:FA:B0:28:B5:1E:52:63:CB:62` |
| Release CI (keystore `flex-release.jks`) | `E3:17:61:79:D8:79:94:5A:7E:6E:54:4D:E4:09:C0:68:B2:5C:1A:95` | `2A:A7:5D:1A:68:0A:5D:23:36:A2:8A:DC:B3:56:DC:50:51:FD:55:73:C4:F4:CD:06:EB:E7:B0:F0:D2:71:52:20` |

> **C'est la cause n°1 de « Connexion Google impossible » sur l'APK de la CI.**
> L'APK publié par GitHub Actions est signé avec la clé **release**
> (`E3:17:…`). Si seul le SHA-1 de debug est enregistré dans Google Cloud,
> Google renvoie `ApiException: 10` (`DEVELOPER_ERROR`) et le sélecteur de
> comptes se ferme immédiatement. Ajouter `E3:17:…` au client OAuth Android
> existant (ou créer un nouveau client avec ce SHA-1), puis **réinstaller**
> l'APK : la configuration Google n'est pas relue à chaud.

Vérifier l'empreinte d'un APK avant de l'installer :

```powershell
apksigner verify --print-certs app-release.apk
```

Pour régénérer l'empreinte debug :

```powershell
keytool -list -v `
  -keystore "$env:USERPROFILE\.android\debug.keystore" `
  -alias androiddebugkey -storepass android -keypass android
```

Avant une publication, ajouter aussi le SHA-1 de Google Play App Signing si
l'application est distribuée par le Play Store.

## 3. Configurer le backend

Dans `backend/.env` (ou les variables d'environnement Render) :

```env
GOOGLE_CLIENT_ID=1234567890-abcdef.apps.googleusercontent.com
```

Plusieurs audiences peuvent être acceptées en les séparant par des virgules
(par exemple le client Web et le client Android).

Appliquer la migration qui rend le téléphone facultatif pour les comptes Google :

```sh
cd backend
go run ./cmd/migrate up
```

Le backend vérifie localement la signature RS256 de l'ID token avec les clés
publiées par Google (JWKS mis en cache), puis vérifie l'émetteur, l'audience,
l'expiration et le caractère vérifié de l'e-mail.

## 4. Comptes existants et nouveaux comptes

Trois cas sont couverts automatiquement :

1. **Compte Google déjà associé** : le backend retrouve l'utilisateur via le
   `sub` Google (colonne `google_sub`) et ouvre sa session Flex.
2. **Compte Flex avec le même e-mail** : Google a vérifié cet e-mail, le compte
   est donc associé automatiquement au premier login Google. L'utilisateur
   peut ensuite se connecter sans mot de passe.
3. **Aucun compte Flex** : un compte sans mot de passe est créé avec le rôle
   `voyageur` ; le téléphone peut être complété plus tard depuis le profil.

Un utilisateur dont le compte Flex utilise un **autre e-mail** (ou un numéro de
téléphone uniquement) peut associer Google depuis **Profil → Associer mon compte
Google** (`POST /api/v1/auth/google/link`, authentifié). Une fois associé, il
peut se connecter avec Google sans mot de passe.

La migration `009_google_linking` ajoute la colonne `google_sub` et son index
unique ; elle s'applique automatiquement au déploiement (`./migrate up`).

## 5. Lancer l'application

```sh
flutter run ^
  --dart-define=API_BASE_URL=https://votre-api.onrender.com/api/v1 ^
  --dart-define=GOOGLE_WEB_CLIENT_ID=1234567890-abcdef.apps.googleusercontent.com
```

L'identifiant `GOOGLE_WEB_CLIENT_ID` est public : il peut être passé dans la
configuration CI/CD. Ne jamais committer de secret OAuth dans le dépôt.

## 6. Dépannage

| Symptôme | Cause probable |
| --- | --- |
| « Google refuse cette version de l'application : son empreinte SHA-1… » | `ApiException: 10` (`DEVELOPER_ERROR`). Le package ou le SHA-1 de l'APK installé n'est pas enregistré dans le client OAuth **Android**. Voir la section 2. |
| `Google n'a pas fourni de jeton` | `serverClientId` manquant, client Android absent, ou SHA-1 non reconnu. |
| `GOOGLE_TOKEN_INVALID` (401) | `GOOGLE_CLIENT_ID` backend différent de `GOOGLE_WEB_CLIENT_ID`. Vérifier aussi que la variable GitHub `GOOGLE_WEB_CLIENT_ID` ne contient pas l'ID du client **Android** par erreur. |
| `GOOGLE_NOT_CONFIGURED` (503) | `GOOGLE_CLIENT_ID` vide côté backend. |
| `GOOGLE_ACCOUNT_CONFLICT` (409) | Ce compte Google est déjà associé à un autre compte Flex. |
| `GOOGLE_ALREADY_LINKED` (409) | Le compte Flex a déjà un autre compte Google associé. |
| `403 access_denied` / « app not verified » | Écran de consentement OAuth en mode **Testing** : ajouter l'adresse Google testée dans **Test users**, ou publier l'application. |
| `404 page not found` sur `/auth/google` | Le backend déployé ne contient pas encore le code Google : redéployer le dernier commit (changer une variable d'environnement ne reconstruit pas l'image). |
| Le sélecteur ne s'ouvre pas | Tester sur un appareil/émulateur avec les Google Play Services. |
| La connexion échoue puis « Réessayer » ne rouvre pas le sélecteur | Corrigé : chaque nouvelle tentative déconnecte d'abord la session Google native (`signOut`) pour forcer le sélecteur de comptes. |

### Diagnostic intégré (sans `adb logcat`)

Quand la connexion Google échoue, le bottom sheet propose **« Afficher les
détails »** puis **« Copier le diagnostic »**. Le texte copié contient :

- le commit CI utilisé pour construire l'APK (`BUILD_SHA`) ;
- le `packageName` et le **SHA-1 réel de l'APK installé** (lu nativement) ;
- la version Android et la version de l'application ;
- le client OAuth Web compilé dans l'app ;
- le message d'erreur et le code technique exact (`PlatformException`, statut
  HTTP, corps de réponse).

C'est ce bloc qu'il faut transmettre au support : il permet de vérifier en une
lecture que le SHA-1 installé correspond bien à celui enregistré dans Google
Cloud.

> Après avoir corrigé Google Cloud, **désinstaller puis réinstaller** l'APK (le
> SHA-1 est lu à l'installation).

> `com.example.flex` est un identifiant de démonstration. Pour une publication
> Play Store, utiliser un identifiant propre (par exemple `bj.flex.app`) et
> recréer le client OAuth Android avec le nouveau package + SHA-1.
