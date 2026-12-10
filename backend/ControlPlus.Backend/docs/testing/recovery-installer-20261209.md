# Recuperación e instalador 1.1.0 — 9 de diciembre de 2026

## Alcance

- PostgreSQL 18 existente: acepta y comprueba la contraseña actual sin cambiarla.
- Recuperación real desde `.dump` o `.dump.cpbk` en una instalación existente o en un computador nuevo.
- Kit descargable sin secretos ni datos y paquete de entrega con instalador y documentos.
- Sin migraciones y sin acceso a la base real `controlplus`.

## Validación local acreditada durante el desarrollo

- Parser de PowerShell 5.1 sin errores para instalador, trabajador y recuperación.
- Pester: 32/32 pruebas de contraseña existente, comprobación previa, estado de la interfaz y confirmación de recuperación.
- .NET focalizado: 9/9 pruebas de comandos sin arranque de API y contenido cerrado del kit.
- Publicación autocontenida `win-x64`: incluye los 12 archivos requeridos bajo `recovery/`.
- Angular focalizado de Soporte y continuidad: 31/31 junto con las pruebas concurrentes de caja ejecutadas en el mismo corte.
- Previsualizaciones del instalador y recuperación revisadas en los modos de instalación existente y computador nuevo; no se observaron recortes ni controles inaccesibles.
- Validación completa: compilación .NET sin advertencias ni errores, 450/450 pruebas .NET sin integración, 897/897 pruebas Angular y compilación Angular correcta. El árbol probado incluía cambios concurrentes de caja y estilos, excluidos de esta entrega.
- Pester ampliado con dependencias y versionamiento: 77/77. Los intentos restringidos de .NET fallaron por permisos de archivos/red; la repetición autorizada de los mismos comandos pasó.
- Los documentos Word y sus PDF (4, 6 y 8 páginas) se revisaron visualmente conservando la plantilla. Los PDF se generaron desde el renderizado de páginas de Word.

`Test-ControlPlusInstaller.ps1` queda ampliado para ejecutar en un clúster temporal una recuperación confirmada,
conservar la base anterior, forzar una falla posterior al intercambio, comprobar el rollback y descartar la
preparación. El escenario usa puertos distintos de 5432/5000 y bases `controlplus_test_*`. Su ejecución completa
requiere PostgreSQL 18 instalado; el CI o un equipo con esas herramientas debe acreditarla antes de distribuir.
