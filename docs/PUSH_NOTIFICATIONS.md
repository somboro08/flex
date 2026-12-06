# Notifications Flex — in-app et push (FCM)

Flex envoie désormais **deux canaux complémentaires** :

1. **In-app** : chaque action (réservation, visite, message, paiement, audit)
   crée une ligne dans la table `notifications`. La cloche de l'accueil affiche
   le nombre non lu, et un appui ouvre l'écran concerné.
2. **Push** : si Firebase est configuré, le backend envoie aussi une
   notification système via **Firebase Cloud Messaging HTTP v1**. Si Firebase
   n'est pas configuré, le push est simplement ignoré : l'application continue
   de fonctionner avec les notifications in-app.

## Ce qui a été ajouté

### Backend

- Table `device_tokens` (migration `010_device_tokens`) : un enregistrement par
  appareil, réassigné automatiquement si un autre compte se connecte sur le
  même téléphone.
- `POST /api/v1/notifications/device-token` : enregistre l'identifiant
  d'installation Firebase de l'appareil.
- `DELETE /api/v1/notifications/device-token` : le supprime à la déconnexion.
- `internal/services/push_service.go` : envoi FCM HTTP v1 avec le compte de
  service Google (JWT RS256 → jeton OAuth2 → `messages:send`). Aucun SDK
  Firebase côté Go.
- `Notifier` déclenche le push en arrière-plan, sans ralentir la réponse API.
  Les identifiants devenus invalides sont supprimés automatiquement.
- L'audit d'un logement émet maintenant `listing_certified` (ou un message
  système en cas de refus) au propriétaire.

### Application Flutter

- `NotificationCenter` : compteur non lu partagé, rafraîchi toutes les 30 s et
  après chaque action.
- Badge sur la cloche d'accueil.
- Appui sur une notification : marque comme lue puis ouvre l'écran adapté
  (`/bookings`, `/hote-visits`, `/conversations`, `/listing/:id`).
- `PushNotificationService` : permission Android 13+/iOS, enregistrement FCM,
  rafraîchissement du badge en premier plan, navigation à l'ouverture d'un push.
- Canal Android `flex_default` créé nativement (`MainActivity`).

## Configuration Firebase (à faire une seule fois)

### 1. Projet Firebase

1. Ouvrir <https://console.firebase.google.com> et créer (ou réutiliser) un
   projet.
2. Ajouter une application Android avec le package **`com.example.flex`**.
3. Enregistrer l'empreinte SHA-1 de l'APK de release :
   `E3:17:61:79:D8:79:94:5A:7E:6E:54:4D:E4:09:C0:68:B2:5C:1A:95`.
   (C'est la même empreinte que celle du client OAuth Android.)
4. Télécharger `google-services.json`.

### 2. Secret GitHub pour l'APK

Dans **GitHub → Settings → Secrets and variables → Actions**, créer :

| Secret | Contenu |
| --- | --- |
| `GOOGLE_SERVICES_JSON` | Le contenu brut de `android/app/google-services.json` |

Le workflow écrit ce fichier avant la compilation et passe
`--dart-define=FCM_ENABLED=true`. Sans ce secret, le build réussit quand même
et le push est désactivé.

### 3. Compte de service pour le backend

1. Firebase Console → ⚙️ **Project settings** → **Service accounts**.
2. **Generate new private key** → télécharger le JSON.
3. Dans Render, ajouter la variable d'environnement :

| Variable | Contenu |
| --- | --- |
| `FIREBASE_CREDENTIALS_JSON` | Le contenu brut du JSON du compte de service |

> Ne jamais committer ces fichiers. `android/app/google-services.json` et
> `ios/Runner/GoogleService-Info.plist` sont dans `.gitignore`.

Le backend lit `project_id`, `client_email` et `private_key`. Si la variable
est absente ou invalide, il logue un avertissement et désactive le push.

### 4. Redéployer le backend

Les nouveaux endpoints (`POST`/`DELETE /notifications/device-token`) et la
migration `010_device_tokens` n'existent qu'après un **redéploiement** du
service Render :

1. Render → service `flex-api` → **Manual Deploy → Deploy latest commit**.
2. Attendre la fin du déploiement (le conteneur exécute `./migrate up` au
   démarrage ; la table `device_tokens` est créée automatiquement).
3. Vérifier `GET /api/v1/health` (200) puis, sans jeton,
   `POST /api/v1/notifications/device-token` doit répondre **401** (route
   présente) et non 404.

Sans cette étape, l'application reçoit les notifications in-app mais le
téléphone ne s'enregistre pas pour le push.

### 5. iOS (plus tard)

1. Ajouter l'application iOS dans Firebase et télécharger
   `GoogleService-Info.plist` dans `ios/Runner/`.
2. Téléverser une clé APNs dans Firebase → **Cloud Messaging**.
3. Activer la capability **Push Notifications** dans Xcode.

Le workflow actuel ne construit que l'APK Android ; iOS est à configurer au
moment où une build iOS sera produite.

## Fonctionnement du push

- L'application appelle `FirebaseMessaging.register()` et reçoit le **Firebase
  Installation ID (FID)** via `onRegistered`.
- Elle l'envoie au backend avec `POST /notifications/device-token`.
- À chaque notification, `Notifier` écrit en base puis appelle FCM avec
  `message.fid` (HTTP v1), le titre, le corps et les données
  `type` / `refId` / `notificationId`.
- Au tap, l'application calcule la route avec
  `lib/core/notifications/notification_routes.dart` et ouvre l'écran.
- En premier plan, un bandeau in-app s'affiche et le badge se met à jour ; en
  arrière-plan, Android affiche la notification système.

## Vérifications

```bash
# Backend
cd backend
go build ./...
go run ./cmd/migrate up   # applique 010_device_tokens

# Flutter
flutter analyze
```

Sur l'appareil :

1. Se connecter.
2. Vérifier que la table `device_tokens` contient une ligne pour l'utilisateur.
3. Depuis un autre compte, créer une réservation ou envoyer un message.
4. L'écran Notifications doit afficher l'événement, et le téléphone doit
   recevoir un push (application en arrière-plan).

## Dépannage

| Symptôme | Cause probable |
| --- | --- |
| Aucun push, aucune erreur | `FCM_ENABLED=false` (secret `GOOGLE_SERVICES_JSON` absent) ou `FIREBASE_CREDENTIALS_JSON` absent sur Render. |
| Push refusé `UNREGISTERED` | L'app a été désinstallée ou l'installation a changé : le token est supprimé automatiquement à l'envoi suivant. |
| Pas de notification Android 13+ | Permission « Notifications » refusée : la réactiver dans les réglages de l'application. |
| `API key not valid` / `project not found` | Le `google-services.json` et le compte de service ne viennent pas du même projet Firebase. |
| L'APK ne compile pas après ajout de Firebase | Vérifier que `google-services.json` correspond bien au package `com.example.flex`. |
