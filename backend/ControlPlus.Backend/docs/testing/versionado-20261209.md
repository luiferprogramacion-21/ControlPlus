# Versionamiento de ControlPlus 1.0.0

Petición del usuario: reunir los archivos finales en una carpeta y numerar el sistema. Se conserva
el diseño aprobado; únicamente se añade el número al pie de ingreso y al menú de la cuenta.

## Coherencia

- Fuente única: `frontend/package.json.version`, inicialmente `1.0.0`.
- El archivo de bloqueo identifica la misma versión tanto en su raíz como en `packages[""]`.
- .NET toma el valor con funciones nativas de MSBuild, sin ejecutar herramientas externas.
- API, Application, Domain e Infrastructure usan producto `1.0.0` y binario `1.0.0.0`.
- La salud general expone `version` sin abrir una conexión. La prueba HTTP intercepta y prohíbe
  cualquier apertura; no depende de PostgreSQL.
- El manifiesto, `VERSION.txt`, LEEME y el ZIP incluyen la versión; el commit identifica la compilación.
- El instalador rechaza versiones ausentes, incoherentes o con formatos que .NET no admite.

## Validación

Compilación .NET del 9 de diciembre sin advertencias ni errores; 441 pruebas sin integración
aprobadas (107 Domain, 49 Infrastructure y 285 API), incluidas las dos nuevas de salud y metadatos.
Los 10 scripts PowerShell se analizaron en Windows PowerShell 5.1 sin errores. Las 45 pruebas
ligeras de versión y dependencias pasaron, sin omitidas. Verifican el archivo de bloqueo, el número
del producto, la conservación de hashes y la identificación exacta mediante versión y commit.

Antes de la interrupción del 3 de diciembre terminaron las 893 pruebas Angular y su compilación
de producción. Desde esa comprobación no se ha modificado código Angular. El paquete final se
verifica al cerrar esta entrega. No se accede a la base real ni se cambia el servicio de la tienda.

Los seis documentos finales conservan la plantilla y sus ediciones documentales: ficha 1.0,
instalación 2.0 y respaldos 1.0. Se revisaron sus 16 páginas (4 + 5 + 7). Las fechas de edición
son históricas y las pantallas de respaldo incluyen datos de ejemplo identificados como tales.
