# Sigilo — mensajería cifrada de extremo a extremo (iOS)

App de iPhone (SwiftUI, iOS 17+) para enviar **texto, fotos, vídeos y notas de voz** entre teléfonos que tengan la app, con cifrado de extremo a extremo al estilo Signal. Sin dependencias externas: solo frameworks de Apple (CryptoKit, CloudKit, AVFoundation, PhotosUI, LocalAuthentication).

## Abrir y ejecutar

1. Abre `Sigilo.xcodeproj` en **Xcode 16 o posterior**.
2. En *Signing & Capabilities* elige tu equipo, cambia el *Bundle Identifier* (`com.example.sigilo`) y el contenedor de iCloud (`iCloud.com.example.sigilo`, también en `Sigilo/Transport/Transport.swift → AppConfig`).
3. En el [panel de CloudKit](https://icloud.developer.apple.com), en tu contenedor, crea el tipo de registro **`Envelope`** con los campos:
   - `recipient` (String, **Queryable**)
   - `payload` (Bytes)
   - `attachment` (Asset)
   - y marca `recordName` como **Queryable** (necesario para las consultas).
4. Instala la app en dos iPhone reales con sesión de iCloud iniciada (las notificaciones push no llegan al simulador).
5. Cada persona abre *Añadir contacto*, enseña su QR y escanea el de la otra. Comparad el número de seguridad.

Tests: `⌘U` ejecuta `SigiloTests` (trinquete, sobres sellados, cifrado de archivos, relleno, QR).

## Cómo se protege la información

| Capa | Qué hace |
|---|---|
| **Identidad** | Par de claves X25519 creado en el iPhone y guardado en el Llavero con `ThisDeviceOnly`: nunca va a iCloud ni a copias de seguridad. |
| **Alta de contactos** | Solo por QR en persona, así que la clave pública es auténtica. Número de seguridad de 60 dígitos para verificarlo. La app **rechaza mensajes de quien no esté en tus contactos**. |
| **Double Ratchet** | Cada mensaje tiene su propia clave (HKDF-SHA256 + HMAC-SHA256), cifrada con ChaCha20-Poly1305. Hay secreto hacia adelante, se recupera sola tras un compromiso y no admite repeticiones. Si un mensaje no es auténtico, el estado no cambia. |
| **Remitente sellado** | El sobre exterior va cifrado con una clave efímera hacia el destinatario: el servidor solo ve un buzón (hash de la clave) y bytes opacos. |
| **Relleno** | Los mensajes se rellenan hasta múltiplos de 256 bytes para ocultar su longitud. |
| **Adjuntos** | Cada archivo usa una clave aleatoria de 256 bits y se cifra en bloques de 64 KiB autenticados (no se pueden reordenar ni truncar). La clave viaja dentro del mensaje cifrado y se comprueba el SHA-256. |
| **Metadatos de fotos y vídeos** | Antes de enviarlos se eliminan EXIF, GPS y modelo del teléfono (las fotos se recodifican y los vídeos se exportan con `metadataItemFilter = .forSharing()`). |
| **En el teléfono** | La base de datos va cifrada con una clave del Llavero y tiene Protección de Datos de iOS. Los adjuntos se guardan cifrados y se descifran en memoria, o en un temporal que se borra al cerrar o al pasar a segundo plano. |
| **Acceso a la app** | Face ID, Touch ID o código. Si el iPhone no tiene código, la app no se abre. La pantalla se tapa en el selector de apps. |
| **Notificaciones** | Texto genérico («Tienes un mensaje nuevo»), sin contenido ni remitente. |
| **Servidor** | Solo guarda sobres cifrados. El emisor los borra cuando recibe el acuse de entrega. |

## Límites (seguridad honesta)

Ningún sistema es «invulnerable». Esto es lo que **no** cubre esta versión:

- **Teléfono comprometido**: si el iPhone tiene malware, jailbreak o alguien lo usa ya desbloqueado, puede leer lo que se ve en pantalla.
- **Metadatos en CloudKit**: Apple puede ver que un buzón recibe sobres, cuándo, cuántos y de qué tamaño aproximado, y qué usuario de iCloud (identificador opaco) los creó. No ve contenido ni remitente.
- **Primer mensaje**: hasta la primera respuesta, el secreto hacia adelante se basa en las claves de identidad, como en Signal sin *prekeys* de un solo uso. A partir de la primera respuesta es completo.
- **Un dispositivo por persona**: no hay sincronización entre varios dispositivos ni copia de seguridad de mensajes, a propósito.
- **Sin auditoría externa**: antes de usarla en un entorno de riesgo real conviene una auditoría de seguridad profesional. Para comunicaciones críticas hoy, Signal es la referencia.
- **Exportación**: la app usa cifrado. En App Store Connect hay que responder a las preguntas de exportación (`ITSAppUsesNonExemptEncryption` está en `Config/Info.plist`).

## Estructura

```
Sigilo/
  App/         SigiloApp (arranque, push, bloqueo)
  Crypto/      Keychain, Identity + SafetyNumber, DoubleRatchet, SealedEnvelope, FileCipher
  Model/       Contact, ChatMessage, WirePayload, Invitation (QR)
  Storage/     SecureStore (BD cifrada), MediaVault (adjuntos cifrados)
  Transport/   MessageTransport (protocolo) + CloudKitTransport
  Services/    Messenger (envío, recepción, acuses)
  UI/          Contactos, chat, QR, fotos/vídeo/audio, ajustes
SigiloTests/   Tests de criptografía
Config/        Info.plist (modo segundo plano) y entitlements (iCloud, push)
```

Para usar un servidor propio en lugar de CloudKit, implementa el protocolo `MessageTransport` (4 métodos) y pásalo a `Messenger(transport:)`.
