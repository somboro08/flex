# Flex — Application Flutter

Réseau d'hébergement économique sécurisé pour les villes secondaires d'Afrique de l'Ouest.

## Architecture

L'application Flutter communique avec le backend REST Flex (Go, Gin, PostgreSQL) via le client Dio centralisé. L'authentification et les données distantes sont gérées par l'API ; les jetons JWT sont conservés dans le stockage sécurisé de la plateforme (Keystore Android, Keychain iOS, WebCrypto sur le web).

## Structure

```
lib/
├── config/api_config.dart       # URL centrale de l'API
├── main.dart                    # Entrée, navigation et splash
├── services/
│   ├── api_client.dart          # Client HTTP Dio
│   ├── auth_service.dart        # Authentification API + JWT
│   └── storage_service.dart     # Préférences locales (favoris, récents)
├── models/
├── screens/
├── theme/
└── widgets/
```

## Configuration de l'API

L'adresse du backend est fournie au build Flutter via `API_BASE_URL`, sans modifier les fichiers Dart :

```bash
# Web / iOS simulator
flutter run --dart-define=API_BASE_URL=http://localhost:8080/api/v1

# Android emulator
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080/api/v1

# Build de production
flutter build apk --dart-define=API_BASE_URL=https://flex-1wlr.onrender.com/api/v1
```

La configuration est centralisée dans `lib/config/api_config.dart` et les requêtes utilisent `lib/services/api_client.dart`. Ne codez pas une URL différente dans chaque service.

Le backend Go possède sa propre configuration dans `backend/.env.example`. Renseigner notamment `API_PUBLIC_URL`, `CORS_ALLOWED_ORIGINS`, les secrets JWT, la base de données et les paramètres SMTP/SMS dans l'environnement de déploiement. Voir [backend/README.md](backend/README.md).

## Authentification

- Inscription : nom, prénom, téléphone, mot de passe, e-mail facultatif.
- Connexion : téléphone + mot de passe.
- Sessions : JWT access token (15 min) + refresh token (7 jours).
- Profil courant : `GET /api/v1/me`.
- Déconnexion : révocation du refresh token côté API puis suppression locale.

Le backend expose aussi des routes OTP, mais l'envoi SMS/e-mail et le flux de validation doivent être finalisés côté serveur avant d'activer cette expérience en production. L'authentification Google n'est pas disponible tant qu'une route OAuth sécurisée n'est pas ajoutée au backend.

## Développement

```bash
flutter pub get
flutter analyze
flutter test
```

Pour le backend, consulter [backend/README.md](backend/README.md).
