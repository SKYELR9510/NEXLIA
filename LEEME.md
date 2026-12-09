# NEXLIA — marcador estilo iPhone con contactos y bloqueador de spam

App: **NEXLIA** (`com.nexlia.phone`). Flutter para la interfaz, Kotlin para llamadas y bloqueo.

## Instalar

**Recomendado:** descarga `NEXLIA.apk` de la última versión en [Releases](https://github.com/SKYELR9510/NEXLIA/releases). Las versiones publicadas se instalan encima de la anterior.

Al abrir la app, acepta los permisos y toca **Activar** para dejarla como Teléfono predeterminado. Sin ese paso no recibe llamadas ni bloquea spam.

## Compilar

El repositorio es un proyecto Flutter completo con versiones fijas:

- Flutter **3.50.0** (Dart 3.14.0), JDK 17.
- Dependencias exactas en `pubspec.lock`; Gradle 9.5.0, Android Gradle Plugin 9.3.1 y Kotlin 2.4.20 en `android/`.

```
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build apk --debug
cd android && ./gradlew :app:testDebugUnitTest
```

En Windows, `instalar.bat` comprueba la versión de Flutter y descarga las dependencias.

Un APK compilado en la PC se firma con la clave debug local y **no** se instala encima de las releases oficiales.

### CI

- `Verificación` (`.github/workflows/verificacion.yml`): análisis, pruebas Dart y Kotlin, compilación debug y sintaxis PHP en cada rama y Pull Request.
- `Compilar APK` (`.github/workflows/apk.yml`): en cada push a `main` ejecuta primero la verificación; solo si pasa, compila la release firmada, comprueba el certificado y la publica.

### Xiaomi (HyperOS)
En Ajustes > Apps > NEXLIA > Otros permisos, activa **Mostrar en pantalla de bloqueo** y **Abrir ventanas nuevas en segundo plano**, y pon **Sin restricciones** en ahorro de batería. Si no, la pantalla de llamada entrante puede no aparecer con el teléfono bloqueado.

## Qué trae

- Pestañas **Teléfono** (marcador con sugerencias), **Contactos** (favoritos, índice A–Z), **Recientes** (agrupadas por día), **Buzón** y **Más**.
- **Pantalla de llamada** propia: contestar, rechazar, rechazar con mensaje, silenciar, teclado, altavoz, agregar, espera, Bluetooth; fondo, video y tono propios.
- **Bloqueo de llamadas** (Más > Bloqueo de llamadas): desconocidos, serie 500, ocultos, internacionales, prefijos, lista propia, base en línea y registro.

## Base de datos en línea (carpeta `servidor`)

Requiere PHP 8.0+ y MySQL 5.7+ o MariaDB 10.3+, siempre por **https**.

1. Copia `config.example.php` como `nexlia_spam_config.php` **una carpeta por encima de la pública** (o como `config.php` junto a `spam_api.php`) y completa la base de datos y una clave larga. Ese archivo no se sube al repositorio.
2. Crea las tablas: `php migrar.php` (aplica `schema.sql` y `migraciones/*.sql` pendientes). Sin consola, ejecuta esos `.sql` en orden desde phpMyAdmin.
3. Sube `spam_api.php` y, en la app: Spam > Servidor, escribe la dirección y la clave, y toca **Probar conexión**.
4. Cuando todos tus teléfonos usen una versión de la app que envíe la clave por cabecera, pon `clave_en_url => false` para que la clave deje de quedar en los registros del servidor.

Protecciones: límites de frecuencia por IP (se guarda una huella, no la IP) y por dispositivo, los reportes caducan a los 180 días salvo los números confirmados a mano, y `apelar` guarda solicitudes para revisión manual (nunca quita un número solo). Para confirmar un número a mano: `UPDATE spam_numeros SET confirmado = 1 WHERE numero = '…'`.

Pruebas: `php servidor/tests/api_test.php` (necesita una base de datos de pruebas; ver variables `TEST_DB_*` al inicio del archivo). La base empieza vacía y se llena con los reportes hechos desde la app.

## Archivos

- `lib/`: interfaz (Flutter). `test/`: pruebas Dart.
- `android/kotlin/`: llamadas, contactos y motor de spam (`Spam.kt` tiene las reglas, en orden). `android/test/`: pruebas Kotlin.
- `android/app/src/main/AndroidManifest.xml`: permisos y servicios.
- `servidor/`: API de spam (PHP + MySQL).
- `docs/`: arquitectura y auditorías.
