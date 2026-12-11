# Versionado y entregas de ControlPlus

La primera entrega numerada fue **1.0.0** y la recuperación guiada se entrega como **1.1.0**. El número corresponde al sistema completo: pantalla,
API e instalador. Las ediciones de los documentos se conservan por separado.

## Una fuente para el número

`frontend/package.json`, propiedad `version`, es la fuente. Angular la importa al compilar,
`Directory.Build.props` la usa para los ensamblados .NET y el empaquetador la incluye en el
manifiesto y el nombre del ZIP. El archivo de bloqueo de npm debe tener la misma versión.
El commit Git se conserva como identificación exacta de la compilación.

Para preparar la próxima entrega, desde `frontend`:

```powershell
npm.cmd version 1.1.3 --no-git-tag-version --ignore-scripts
```

Desde 01.01.02, pantalla, API, instalador, manifiesto y ZIP muestran XX.YY.ZZ. Cada bloque abarca 00 a 99. El primero indica cambios incompatibles, el segundo funcionalidades compatibles y el tercero correcciones, seguridad o rendimiento. Una versión técnica 1.4.2 se publica como 01.04.02, con etiqueta y carpeta v01.04.02. npm y los metadatos numéricos de .NET conservan los componentes numéricos originales.

## Cierre de una entrega

1. Actualizar `CAMBIOS.md`, el manual y la documentación que corresponda.
2. Revisar solo los cambios propios, ejecutar las comprobaciones obligatorias y subir a `main`.
3. Esperar CI verde. Crear la etiqueta anotada `v<versión>` sobre ese commit y subir solo esa etiqueta.
4. Generar el instalador desde una copia Git limpia, comprobarlo en el entorno temporal y conservar
   sus huellas. Un paquete se identifica por versión y commit; no reemplazar una entrega anterior.
5. Reunir instalador, documentos finales, notas de cambios y verificación en
   `OneDrive\Datos adjuntos\ControlPlus_Entregas\v<versión>`. El índice `LEEME.txt` indica por dónde comenzar.

La carpeta de entrega no contiene contraseñas, configuración privada, datos de la tienda ni
respaldos de operación. Esos elementos se custodian según la guía de respaldo y recuperación.

Desde 01.02.00, generar también el EXE con scripts/installer/New-ControlPlusSetup.ps1 -PackageZip <ZIP> desde la misma copia limpia y entregar su SHA-256. El argumento --verify comprueba el ZIP integrado y --preview ensaya la extracción y las pantallas sin instalar.
