CONTROLPLUS {{PRODUCT_VERSION}} - INSTALACION NUEVA EN WINDOWS X64

Versión del producto: {{PRODUCT_VERSION}}
Identificación técnica (commit): {{SOURCE_COMMIT}}
VERSION.txt conserva esos mismos datos para identificar este paquete al solicitar soporte.

1. El paquete incluye PostgreSQL 18 y .NET. No debe instalarlos por separado.
   Si no existe PostgreSQL, el asistente lo instalará con sus opciones automáticamente.
   Si ya tiene PostgreSQL 18, conserve su contraseña actual; no se actualizará ni reemplazará.

2. Extraiga todo este ZIP en una carpeta del equipo nuevo. No ejecute el instalador dentro del ZIP.

3. Abra Instalar.cmd y acepte el permiso de Administrador de Windows. Complete los datos que pide
   la pantalla: negocio, primer Administrador, contraseña de PostgreSQL y opciones de respaldo.
   Cuando PostgreSQL es nuevo, elija una contraseña de al menos 12 caracteres con mayúscula,
   minúscula y número y confírmela. Puede usar ! @ % _ + . - Guárdela fuera del computador.

4. Espere el mensaje «ControlPlus está instalado» y pulse «Abrir ControlPlus».
   Revise el ingreso, la caja, los periféricos y la configuración de los respaldos antes de vender.

El paquete ya contiene la aplicación, la pantalla y el runtime .NET para Windows x64.
El equipo destino no necesita Node.js, Git ni el SDK de .NET. La preparación funciona sin Internet.
Necesita Windows x64 con permisos de Administrador y Microsoft Edge. El acceso abre Edge con
el guardado de contraseñas desactivado. Esta política impide guardar nuevas contraseñas;
no elimina las que ya estuvieran guardadas en el navegador.

Este instalador crea una operación nueva y vacía. Si ya existen la base controlplus, los roles de
la aplicación o el servicio ControlPlus, se detiene: no borra, restaura ni reemplaza esos datos.
No use este procedimiento para actualizar una tienda que ya está operando.

Las contraseñas se escriben en la pantalla del instalador. No las envíe por chat ni las guarde en
esta hoja. Conserve el kit de recuperación fuera del computador y mantenga una copia local en
un disco separado y una copia externa cifrada.

Si falla, conserve el mensaje que muestra la pantalla. No borre una base ni repita comandos
de migración para forzar el arranque; solicite la revisión del técnico responsable.
