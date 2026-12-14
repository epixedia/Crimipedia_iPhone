# Crimipedia para iPhone · proyecto completo

Este proyecto contiene la aplicación 9.29 y todos sus recursos. Cada ejecución prepara el archivo documental, genera el proyecto Xcode y compila directamente un IPA para iPhone. Hay un único flujo: **Compilar Crimipedia iPhone**.

## Compilar en GitHub

1. Crea un repositorio nuevo, por ejemplo `Crimipedia-iPhone`, con la rama `main`.
2. Descomprime el paquete completo y sube **todo su contenido a la raíz del repositorio**. Las carpetas `Sources`, `Resources`, `Scripts`, `Research`, `Assets.xcassets` y `.github` deben quedar junto a `project.yml` e `Info.plist`. No subas el ZIP completo como archivo: cada archivo del proyecto pesa menos de 20 MiB y puede subirse por separado.
3. Comprueba que existe **`.github/workflows/compilar-iphone.yml`**. Si GitHub no recibió la carpeta `.github`, crea ese archivo con la ruta completa y pega el flujo proporcionado.
4. Abre Actions → **Compilar Crimipedia iPhone** → **Run workflow**, selecciona `main` y espera a que finalice.
5. Descarga el artefacto **Crimipedia-iPhone-IPA**, extrae `Crimipedia-9.29-iPhone.ipa` e instálalo con Sideloadly.

Las piezas de `Resources` permanecen comprimidas en el repositorio. El flujo prepara automáticamente la carpeta `Archive` completa. Todas las piezas pertenecen a este proyecto; no hay que recuperar recursos de entregas anteriores.

## Actualizar el iPhone

El identificador sigue siendo `org.crimipedia.archive`. Usa la misma cuenta de Sideloadly para conservar la instalación existente. Guarda una copia de tu Expediente personal antes de instalar.

El catálogo y las fotografías se consultan sin conexión. Apple MapKit carga el callejero cuando se muestra el mapa. Se incluye el respaldo cartográfico local y se conservan el icono granate, Roboto y las funciones de la aplicación.

## Resultado de la compilación

El IPA se genera después de que **Xcode archive correctamente la aplicación para un dispositivo iPhone**. El proceso comprueba que el paquete contiene el ejecutable arm64 y el catálogo integrado. La firma final se realiza en Sideloadly.

Si la compilación falla, el resumen de Actions y el artefacto **Crimipedia-iPhone-registros** contienen el error real de esa ejecución. El equipo Windows de preparación no dispone de Xcode: el ZIP es el proyecto fuente completo, y el IPA se obtiene en GitHub al completar la compilación.
