# Réveil Arrêt — version Android (Flutter)

## Le plus simple : APK construit par GitHub (sans PC)
1. Crée un compte gratuit sur github.com.
2. Crée un nouveau dépôt (« New repository »), nom : reveil-arret.
3. « Add file » → « Upload files » : envoie TOUT le contenu de ce dossier (y compris le dossier .github).
4. Onglet « Actions » → « Construire l'APK » → « Run workflow ».
5. Après ~8 minutes, ouvre la compilation terminée et télécharge « reveil-arret-apk » (un zip contenant l'APK).
6. Sur le téléphone : ouvre l'APK et autorise « Installer des applis inconnues ».

Alarme qui sonne quand tu approches de ta destination, même écran éteint.

## 1. Installer les outils (une seule fois)
1. Installe **Flutter** : https://docs.flutter.dev/get-started/install (choisis Windows/macOS/Linux → Android).
2. Installe **Android Studio** (il fournit le SDK Android).
3. Dans un terminal : `flutter doctor` → corrige ce qui est en rouge (accepte les licences avec `flutter doctor --android-licenses`).

## 2. Créer le projet
```
flutter create --org ma.radhi --platforms android reveil_arret
```
Puis copie **par-dessus** les fichiers de ce dossier :
- `pubspec.yaml`
- `lib/main.dart`
- `android/app/src/main/AndroidManifest.xml`

## 3. Une modification dans Gradle (obligatoire)
Ouvre `android/app/build.gradle.kts` (ou `build.gradle`) :

Dans le bloc `android { compileOptions { ... } }`, ajoute :
```kotlin
isCoreLibraryDesugaringEnabled = true
```
(en `.gradle` : `coreLibraryDesugaringEnabled true`)

À la fin du fichier, ajoute :
```kotlin
dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
```
(en `.gradle` : `coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'`)

## 4. Lancer
```
cd reveil_arret
flutter pub get
flutter run            # téléphone branché en USB (mode développeur activé)
flutter build apk      # crée l'APK : build/app/outputs/flutter-apk/app-release.apk
```

## Conseils d'usage
- Autorise la position **« Pendant l'utilisation de l'app »** et les notifications.
- Pendant le trajet, une notification « Réveil Arrêt est actif » reste affichée : c'est elle qui garde le GPS allumé écran éteint.
- Sur Xiaomi, Oppo, Samsung… : désactive l'**optimisation de batterie** pour l'app (Paramètres → Batterie), sinon le téléphone peut la couper.
- Le son utilise ta **sonnerie de réveil** et boucle jusqu'à ce que tu appuies sur « J'suis réveillé ».
