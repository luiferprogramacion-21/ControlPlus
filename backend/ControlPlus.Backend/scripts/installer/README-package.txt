CONTROLPLUS - INSTALACION NUEVA EN WINDOWS X64

1. Instale PostgreSQL 18 x64 con su instalador oficial:
   https://www.postgresql.org/download/windows/
   Conserve la ruta predeterminada C:\Program Files\PostgreSQL\18 y el puerto 5432.
   Anote la contraseña que eligió para postgres. Mantenga su servicio en ejecución.

2. Extraiga todo este ZIP en una carpeta del equipo nuevo. No ejecute el instalador dentro del ZIP.

3. Abra Instalar.cmd y acepte el permiso de Administrador de Windows. Complete los datos que pide
   la pantalla: negocio, primer Administrador, contraseña de postgres y opciones de respaldo.

4. Espere el mensaje «ControlPlus está instalado» y pulse «Abrir ControlPlus».
   Revise el ingreso, la caja, los periféricos y la configuración de los respaldos antes de vender.

El paquete ya contiene la aplicación, la pantalla y el runtime .NET para Windows x64.
El equipo destino no necesita Node.js, Git ni el SDK de .NET. PostgreSQL 18 se instala por separado.

Este instalador crea una operación nueva y vacía. Si ya existen la base controlplus, los roles de
la aplicación o el servicio ControlPlus, se detiene: no borra, restaura ni reemplaza esos datos.
No use este procedimiento para actualizar una tienda que ya está operando.

Las contraseñas se escriben en la pantalla del instalador. No las envíe por chat ni las guarde en
esta hoja. Conserve el kit de recuperación fuera del computador y mantenga una copia local en
un disco separado y una copia externa cifrada.

Si falla, conserve el mensaje que muestra la pantalla. No borre una base ni repita comandos
de migración para forzar el arranque; solicite la revisión del técnico responsable.
