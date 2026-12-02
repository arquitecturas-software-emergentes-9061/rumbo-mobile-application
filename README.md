# Rumbo Mobile Application

Base Flutter compartida para la aplicación móvil Android/iOS de pacientes y acompañantes de Rumbo. El escaneo BLE de Fase 1 funciona en Android; la Fase 2 incorpora análisis RSSI en Dart puro. El adaptador BLE iOS queda pendiente.

## Decisiones de la base

- Flutter y Dart para la aplicación móvil, según la decisión del equipo.
- Organización por bounded context y por capas `application`, `domain`, `infrastructure` y `presentation`, siguiendo la estructura del proyecto Restock proporcionado como referencia.
- `go_router` para el shell de navegación, `get_it` para composición de dependencias y `flutter_bloc` disponible para los futuros flujos con estado. La capa de dominio no depende de Flutter, HTTP ni del almacenamiento.
- Tema visual inicial basado en los colores y la navegación inferior del [wireframe móvil de Rumbo](https://www.figma.com/design/AHtjv9ROVjsIrE7UE6rTay/Rumbo---UI-Topic?node-id=33-20659).
- El cliente móvil consumirá el Web Services API REST. El modelo espacial publicado es propiedad de Planning; la sesión y el guiado pertenecen a Navigation.

La estrategia AR prevé un único proyecto Unity/AR Foundation, con ARCore XR Plugin en Android y ARKit XR Plugin en iOS. No se implementa Unity en esta fase.

## Estructura

```text
lib/
  main.dart
  injections.dart
  shared/                 # configuración, navegación y UI compartida
  iam/                    # identidad y control de acceso
  profiles/               # perfiles y preferencias
  planning/               # lectura del modelo espacial publicado
  navigation/             # posicionamiento y guiado interior
  communications/         # avisos y notificaciones
  analytics/              # retroalimentación y telemetría del recorrido
```

Cada contexto incorpora sus capas cuando se implemente el primer caso de uso. Las pantallas del producto siguen siendo marcadores de posición. La ruta debug **Inicio → Diagnóstico BLE** contiene la herramienta Android de la [Fase 1](docs/ble_reference_capture.md) para WI-SP01-02 y WI-TS08-02. El [análisis multiplataforma de Fase 2](docs/multiplatform_ble_phase2.md) cubre WI-SP01-03 mediante modelos y algoritmos compartidos, sin cambiar esa pantalla.

## Ejecutar

Para reproducir la validación de esta rama usa **Flutter 3.44.9 / Dart 3.12.2**. El lockfile alinea
`meta` y `test_api` con las versiones fijadas por ese SDK; conserva las dependencias de aplicación del equipo.
Comprueba `flutter --version` y ejecuta `flutter pub get --enforce-lockfile` antes de las pruebas.
Un SDK diferente puede exigir otras versiones de las dependencias de Flutter; no regeneres el lockfile
como parte de la ejecución normal de tests.

El proyecto Android base ya está incluido; el target iOS todavía no se ha generado y requerirá Mac y Xcode.
Para ejecutar Android necesitas el SDK Android configurado:

```sh
flutter pub get
flutter run --dart-define=RUMBO_API_BASE_URL=http://10.0.2.2:8080
```

`10.0.2.2` es la dirección del host desde el emulador Android. Para un dispositivo físico, usar la dirección accesible del API. IAM ya hace solicitudes reales de inicio de sesión y recuperación de sesión.

Para probar IAM desde Flutter Web con el backend local, inicia la API y usa un puerto Web fijo que esté permitido por CORS:

```sh
flutter run -d chrome --web-port=4200 --dart-define=RUMBO_API_BASE_URL=http://localhost:8080
```

Web utiliza `http://localhost:8080` por defecto si no se define la URL y el emulador Android usa `http://10.0.2.2:8080` en debug. Las builds de release (el APK que se instala) usan por defecto el API de producción `https://rumbo-api-demo.onrender.com`. El backend local permite por defecto el origen web `http://localhost:4200`. Si se usa otro host o puerto, agrégalo a `CORS_ALLOWED_ORIGINS`. El directorio remoto carga destinos publicados con el token del paciente. Consulta [la guía de validación](docs/sprint2_navigation_validation.md) para preparar la sede y probar BLE y AR.

## Próximos pasos

Agregar cada historia dentro de su contexto, empezando por entidades y contratos del dominio, luego aplicación, adaptadores de infraestructura y BLoC/pantallas. La captura BLE Android de Fase 1 y el análisis RSSI compartido de Fase 2 ya están incorporados. La captura iOS, la resolución de posición productiva, AR, FCM y el almacenamiento de sesión se abordarán en sus work items correspondientes.

## APK para demos y entrevistas

Con la exportación de Unity en `../rumbo-ar-unity/Builds/Android/unityLibrary` (sin ella el APK no incluye AR):

```bash
flutter build apk --release
```

El archivo queda en `build/app/outputs/flutter-apk/app-release.apk` y apunta al API de producción. Súbelo como `rumbo-ar.apk` a la release de GitHub de la versión; la landing enlaza a `releases/latest/download/rumbo-ar.apk`.

# Distribución Android con Unity

El workflow **Rumbo Android with Unity** compila desde `main` usando el último commit de `main` de Unity. La APK apunta a Render e incluye en las notas los commits de ambos repositorios.

- Registra un runner dedicado y aislado Windows x64 con la etiqueta `rumbo-unity`. La cuenta que lo ejecuta debe tener Unity Hub con la versión de `ProjectSettings/ProjectVersion.txt`, Android Build Support, licencia activa, Flutter, PowerShell 7, Java 21, el SDK de Android y Firebase CLI. Conserva la misma clave de firma de depuración en `%USERPROFILE%\.android\debug.keystore` para las entregas a evaluadores.
- Configura la variable `RUMBO_FIREBASE_APP_ID` con el identificador de la app Android de Firebase y `RUMBO_FIREBASE_TESTER_GROUP` con `rumbo-evaluadores`. Guarda en el secreto `RUMBO_FIREBASE_CREDENTIALS_JSON` la credencial de una cuenta de servicio del proyecto con el rol Firebase App Distribution Admin. Si el repositorio Unity requiere autenticación, configura `RUMBO_UNITY_READ_TOKEN` con acceso de lectura a su contenido.
- Ejecuta el workflow en `main` con **distribute** desactivado para generar el primer artefacto. Después actívalo en una ejecución manual para invitar a los evaluadores. Cuando se haya comprobado la instalación y la guía AR, configura `RUMBO_AUTO_DISTRIBUTE=true` para distribuir con cada actualización de `main`.
