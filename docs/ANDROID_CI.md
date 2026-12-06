# Configuration des builds Android Flex

Le workflow `.github/workflows/flutter-android.yml` construit l'APK Android et publie le fichier comme artefact GitHub Actions.

## URL de l'API

La valeur transmise à Flutter est la variable de dépôt GitHub Actions :

- Nom : `API_BASE_URL`
- Valeur actuelle : `https://flex-1wlr.onrender.com/api/v1`

Pour la définir ou la modifier :

1. Ouvrir le dépôt GitHub **somboro08/flex**.
2. Aller dans **Settings → Secrets and variables → Actions → Variables**.
3. Cliquer sur **New repository variable**.
4. Saisir `API_BASE_URL` comme nom et l'URL publique de l'API comme valeur.

Cette URL est une configuration publique, pas un secret. Ne placez aucun token, mot de passe ou clé privée dans cette variable.

Si la variable n'est pas encore définie, le workflow utilise temporairement l'URL Render actuelle comme valeur par défaut. Les builds de production refusent les URL qui ne commencent pas par `https://`.

## Connexion Google

Le workflow transmet aussi `GOOGLE_WEB_CLIENT_ID`, l'identifiant public du client
OAuth **Web application** de Google Cloud :

- Nom de la variable : `GOOGLE_WEB_CLIENT_ID`
- Valeur par défaut : le client Web public de Flex

Cette valeur est publique (elle est visible dans toute application Android),
mais l'ID token qu'elle produit est vérifié par le backend avec
`GOOGLE_CLIENT_ID`. Les deux valeurs doivent être identiques. Voir
[GOOGLE_SIGN_IN.md](GOOGLE_SIGN_IN.md) pour créer le client Android et son
empreinte SHA-1.

Chaque APK embarque aussi le commit qui l'a produit
(`--dart-define=BUILD_SHA=$GITHUB_SHA`). En cas d'échec Google, le bouton
**« Afficher les détails »** du bottom sheet permet de copier ce commit, le
package, le SHA-1 réel de l'APK installé et le code d'erreur exact.

## Signature stable de l'APK

Par défaut, un build sans keystore utilise la clé debug du runner GitHub, dont
l'empreinte **change à chaque build**. Google Sign-In refuse alors l'APK
(`ApiException: 10`). Pour avoir une signature stable :

1. Générer un keystore de release (une seule fois) et le sauvegarder :

   ```powershell
   keytool -genkeypair -v `
     -keystore android/app/flex-release.jks `
     -alias flex -keyalg RSA -keysize 2048 -validity 10000 `
     -storepass "<mot-de-passe>" -keypass "<mot-de-passe>" `
     -dname "CN=Flex, OU=Mobile, O=Flex, L=Cotonou, ST=Littoral, C=BJ"
   ```

2. Ajouter ces secrets dans **Settings → Secrets and variables → Actions →
   Secrets** :

   | Secret | Valeur |
   | --- | --- |
   | `KEYSTORE_BASE64` | contenu base64 du fichier `.jks` |
   | `KEYSTORE_PASSWORD` | mot de passe du keystore |
   | `KEY_ALIAS` | `flex` |
   | `KEY_PASSWORD` | mot de passe de la clé |

   > **Keystore PKCS12** : `keytool` crée par défaut un keystore PKCS12 et
   > ignore un `-keypass` différent du `-storepass`. Utiliser donc **la même
   > valeur** pour `KEYSTORE_PASSWORD` et `KEY_PASSWORD`. Sinon Gradle échoue
   > avec `Given final block not properly padded`.

   Encodage base64 sous PowerShell :

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("android/app/flex-release.jks")) |
     Set-Content -NoNewline -Encoding ascii keystore.b64
   ```

3. Enregistrer le **SHA-1 du keystore de release** dans le client OAuth
   **Android** (Google Cloud). Le workflow affiche l'empreinte utilisée dans
   l'étape **Verify APK signature**. Keystore actuel :

   ```
   package : com.example.flex
   SHA-1   : E3:17:61:79:D8:79:94:5A:7E:6E:54:4D:E4:09:C0:68:B2:5C:1A:95
   SHA-256 : 2A:A7:5D:1A:68:0A:5D:23:36:A2:8A:DC:B3:56:DC:50:51:FD:55:73:C4:F4:CD:06:EB:E7:B0:F0:D2:71:52:20
   ```

   Sans cette étape, l'APK de release installé affiche « Connexion Google
   impossible » : Google renvoie `ApiException: 10` (`DEVELOPER_ERROR`) car le
   couple package + SHA-1 est inconnu. Le SHA-1 de debug (`FA:42:…`) ne
   s'applique **pas** à l'APK signé par la CI.

4. Ne jamais committer `key.properties`, le `.jks` ni les mots de passe.
   Sauvegarder le keystore : sans lui, les mises à jour ne pourront plus
   s'installer par-dessus l'application existante.

Sans ces secrets, le workflow continue de fonctionner mais signe avec la clé
debug du runner et affiche un avertissement.

## Notifications push (optionnel)

Le workflow accepte un secret supplémentaire, `GOOGLE_SERVICES_JSON`, contenant
le fichier `google-services.json` de Firebase. S'il est présent :

- le fichier est écrit dans `android/app/google-services.json` (git-ignoré) ;
- le plugin Google Services est appliqué au build ;
- l'APK est compilé avec `--dart-define=FCM_ENABLED=true`.

S'il est absent, l'APK se compile normalement et le push est simplement
désactivé ; les notifications in-app restent disponibles. La procédure complète
(Firebase, compte de service Render, tests) est décrite dans
[PUSH_NOTIFICATIONS.md](PUSH_NOTIFICATIONS.md).

## Récupérer l'APK

Après un push sur `main` ou sur la branche de configuration, ou après une exécution manuelle :

1. Ouvrir l'onglet **Actions**.
2. Sélectionner le workflow **Flutter Android CI**.
3. Ouvrir une exécution terminée.
4. Télécharger l'artefact **flex-android-release**.

## Commandes locales

Développement sur émulateur Android :

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080/api/v1
```

Build Android de production :

```bash
flutter build apk --release --dart-define=API_BASE_URL=https://flex-1wlr.onrender.com/api/v1
```

Le workflow comporte deux contrôles séparés : analyse/tests Flutter et compilation de l'APK. L'APK est publié même si le job d'analyse échoue, afin de pouvoir diagnostiquer les deux résultats indépendamment.
