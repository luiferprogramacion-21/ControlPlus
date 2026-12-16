# Cambios de ControlPlus

## 01.03.00 — Panel del propietario

El propietario de la instalación puede pausar o reactivar las altas de créditos y apartados, consultar los pendientes y revisar el historial desde Administración. La vinculación requiere confirmar su cuenta en el equipo de la tienda.

## 01.02.02 — 11 de diciembre de 2026

- «Restaurar operación» abre la pantalla de ControlPlus para confirmar la contraseña del Administrador, elegir una copia verificada y revisar el resumen antes de recuperar los datos. Requiere la activación de permisos locales por el instalador.
- El EXE prepara la recuperación durante la instalación o actualización e incluye el manual ilustrado, las guías y la ficha técnica.

## 01.02.01 — 11 de diciembre de 2026

- Catálogo pasa a llamarse Productos. El listado empieza por el nombre y los filtros muestran los conteos de stock bajo, agotados y productos sin precio.

## 01.02.00 — 10 de diciembre de 2026

- En el cierre de caja se retira la tabla de billetes y se amplía el campo Efectivo contado para escribir directamente el total.
- Instalador EXE para Windows x64 con instalación, actualización o reinstalación conservando los datos, recuperación y desinstalación desde Aplicaciones instaladas.

## 01.01.03 — 10 de diciembre de 2026

- El instalador abre la herramienta de recuperación incluida en la subcarpeta del ZIP. Si falta, deshabilita la opción y explica cómo recuperar los archivos necesarios.

## 01.01.02 — 10 de diciembre de 2026

- El sistema, el instalador y la carpeta de entrega muestran la versión con dos dígitos por bloque.
- El carné de operador lleva el logo completo de ControlPlus a la izquierda, el nombre del establecimiento debajo y una ola suave sobre los datos del operador. El diseño se usa en pantalla, JPG, PDF e impresión térmica.

## 1.1.1 — 10 de diciembre de 2026

- Al continuar la instalación nueva, un aviso indica el campo que requiere atención y explica cómo corregirlo. Las contraseñas de PostgreSQL tienen avisos específicos para longitud, caracteres, mayúsculas, minúsculas, números y confirmación.

## 1.1.0 — 9 de diciembre de 2026

- El instalador distingue **Instalar desde cero** y **Recuperar desde una copia**.
- Si PostgreSQL 18 ya existe, se escribe y comprueba su contraseña actual; no se exige inventar una nueva ni se le aplica la regla de 12 caracteres.
- La recuperación guiada acepta copias `.dump` y `.dump.cpbk`, las prepara primero en una base separada y muestra el negocio, productos, ventas y última venta antes de confirmar.
- La recuperación funciona tanto sobre una instalación existente como en otro computador. En una instalación existente conserva una copia de seguridad y la base anterior; ante una falla posterior al intercambio intenta volver automáticamente al estado anterior.
- El Administrador puede descargar desde Soporte y continuidad un kit de recuperación sin datos, contraseñas ni configuración privada.
- La entrega reúne el instalador y los documentos actualizados en un solo ZIP.

Esta versión no agrega migraciones. Recuperar datos reemplaza la operación solo después de escribir `RESTAURAR`; lo registrado después de la copia elegida debe volver a registrarse.

## 1.0.0 — 9 de diciembre de 2026

Primera entrega numerada del sistema. Reúne las funciones existentes y los cambios aprobados:

- Instalador con pantallas para un equipo nuevo, con PostgreSQL 18 y .NET incluidos.
- Inicio vacío: negocio, primer Administrador y caja, sin datos de la tienda de origen.
- Creación de categorías desde el formulario del producto, conservando lo escrito.
- Título «Productos» y aviso visible cuando un precio de venta es menor de $100.
- Versión visible al ingresar, en el menú de la cuenta y en el instalador.
- Guías ilustradas de instalación, respaldo y recuperación, junto a la ficha técnica.

Esta entrega no cambia los datos históricos ni agrega migraciones. La recuperación real sigue el
procedimiento asistido descrito en la guía. La aceptación pendiente con empleados se conserva.
