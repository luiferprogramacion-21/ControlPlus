# Instalar ControlPlus en un equipo nuevo

Desde 01.02.00, abre ControlPlus-Setup-<versión>.exe en Windows x64 y acepta el permiso de administrador. El ejecutable incluye la aplicación, el asistente y PostgreSQL para instalar sin Internet. La entrega también incluye el ZIP para extracción manual.
Permite comenzar **desde cero** o **recuperar una copia**. La instalación desde cero crea el negocio, su primer
Administrador y la caja principal, sin productos, clientes, ventas ni datos de otra tienda. La recuperación usa
una copia elegida por el responsable y puede hacerse sobre una instalación existente o en otro computador.

## Lo que necesitas

- Windows de 64 bits y permiso de Administrador.
- Microsoft Edge instalado. El acceso de ControlPlus lo usa con el guardado de nuevas contraseñas desactivado.
- Si PostgreSQL 18 ya existe, su contraseña actual. Si no existe, el asistente lo instala automáticamente.
- El ZIP completo, descargado de la entrega verificada de ControlPlus.
- Una clave de al menos 12 caracteres para proteger las copias de respaldo; guárdala fuera del computador.

El equipo no necesita Git, Node, Angular ni el SDK de .NET: el runtime y el programa ya vienen en el paquete.
El ZIP incluye el instalador oficial firmado de PostgreSQL 18.7-2. Si hace falta, prepara automáticamente el
servidor, herramientas, runtime de Visual C++, carpeta predeterminada, servicio automático y puerto 5432.
No instala pgAdmin ni Stack Builder. Si PostgreSQL 18 ya está instalado, conserva su servicio y contraseña.
ControlPlus funciona sin Internet después de instalarlo. La subida de copias a OneDrive o Google Drive necesita conexión.

## Instalar

1. Extrae **todo** el ZIP en una carpeta del equipo nuevo. No ejecutes archivos desde la vista comprimida.
2. Abre **Instalar** (`Instalar.cmd`) y acepta el permiso de Administrador de Windows.
3. Elige **Crear un negocio nuevo y vacío**. En **Preparar el equipo**, revisa el estado de PostgreSQL 18: disponible o incluido
   para instalar. Si el equipo ya tiene ControlPlus, esta opción se detiene y conserva sus datos; usa **Recuperar los datos desde una copia de respaldo** si esa es la decisión del responsable.
4. En **Negocio y Administrador**, escribe el nombre del negocio y los datos del primer Administrador. El NIT
   es opcional. La contraseña de ingreso mantiene la regla actual de cuatro números.
5. En **Acceso y respaldos**, si PostgreSQL es nuevo, elige y confirma su contraseña de al menos 12 caracteres,
   con mayúscula, minúscula y número (puedes usar ! @ % _ + . -). Si ya existe, escribe su contraseña actual y
   pulsa **Comprobar conexión**. Una contraseña existente puede ser corta: el asistente no la cambia ni le aplica
   la regla de una contraseña nueva.
   Elige también la clave de las copias.
   Puedes elegir las carpetas del USB y de OneDrive/Google Drive, o seleccionarlas después desde Soporte y continuidad.
6. Revisa el resumen y pulsa **Instalar ControlPlus**. Mantén la ventana abierta hasta que termine.
7. Cuando indique **ControlPlus está instalado**, pulsa **Abrir ControlPlus** e ingresa con el usuario recién creado.

El asistente crea roles limitados y una base nueva, aplica exclusivamente a ella el historial de esquema que lleva
el paquete, configura la caja y deja el servicio con inicio automático. Las contraseñas no se pasan como argumentos
ni se incluyen en el ZIP. La configuración local queda protegida para SYSTEM y Administradores.

El acceso del escritorio y **Abrir ControlPlus** usan Edge. La política obligatoria `PasswordManagerEnabled=0`
impide guardar contraseñas nuevas en Edge del equipo. Conserva las contraseñas que el usuario ya hubiera
guardado; su eliminación se hace desde la configuración del navegador si corresponde.

La instalación automática de PostgreSQL utiliza un archivo de opciones temporal restringido a SYSTEM y
Administradores, y lo retira al terminar. No recibe las contraseñas por línea de comandos. La copia del instalador
se valida con SHA-256 oficial y firma Authenticode de EnterpriseDB antes de ejecutarse.

## Recuperar desde una copia

1. Extrae el ZIP completo, abre **Recuperar** (`Recuperar.cmd`) como Administrador y elige la copia `.dump` o `.dump.cpbk`.
2. Si la copia está cifrada, escribe su contraseña. Si PostgreSQL ya existe, escribe su contraseña actual; si es un
   equipo nuevo, crea y confirma una nueva. Opcionalmente selecciona `api-secrets.json` del equipo anterior para
   conservar ajustes privados compatibles.
3. Pulsa **Preparar copia**. ControlPlus restaura y comprueba primero una base separada; todavía no reemplaza los datos activos.
4. Revisa el nombre del negocio, los conteos y la última venta. Solo si es la copia correcta, escribe `RESTAURAR`,
   marca la confirmación y pulsa **Recuperar datos**.
5. Al terminar, inicia sesión y revisa ventas, caja y existencias. Las operaciones posteriores a la fecha de la copia
   no están incluidas y deben volver a registrarse.

En una instalación existente se crea antes un respaldo de seguridad y la base anterior se conserva con otro nombre.
Si la comprobación final falla después del intercambio, la herramienta intenta devolver automáticamente la base anterior.
En un equipo nuevo instala PostgreSQL 18 si hace falta, crea los roles privados, instala el servicio y conserva la misma
comprobación final de salud. El kit no contiene datos, copias, contraseñas ni configuración privada.

## Antes de comenzar a vender

- Si dejaste las carpetas para después, ve a **Soporte y continuidad**, elige una copia local en un disco distinto
  al de PostgreSQL y una externa en la carpeta sincronizada. Activa ambos destinos y pulsa **Crear respaldo**.
- Comprueba que ambas copias figuren verificadas y prueba la restauración de una de ellas.
- Configura la impresora, el cajón y los lectores que utilizará el negocio.
- Crea los usuarios necesarios, carga tu catálogo y revisa permisos y precios.
- Reinicia Windows en un momento sin operaciones y comprueba que el acceso del escritorio vuelve a funcionar.

## Si aparece un problema

Si hay una base, roles o archivos de una instalación anterior, el asistente se detiene y los conserva.
No borres una base para forzar la instalación. Si un intento nuevo quedó a medias, conserva lo creado y solicita
revisión técnica antes de reintentar. Si falla la conexión, revisa el servicio PostgreSQL 18 y su contraseña.
No envíes contraseñas, claves ni archivos privados por chat ni los adjuntes a capturas.

## Preparar un paquete de entrega

Solo para desarrollo, desde una copia Git limpia con las pruebas y el CI aprobados:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\installer\New-ControlPlusPackage.ps1
```

El constructor compila la pantalla y publica la API autocontenida para `win-x64`, fija la versión de Git, incorpora
el asistente, inventaría las huellas de todos los archivos y produce el ZIP con su SHA-256 separado. No lee User
Secrets ni incorpora respaldos o bases de datos. El contenido de `manifest.json` debe corresponder a la versión aprobada.

Las pruebas de instalación se ejecutan con `scripts/installer/Test-ControlPlusInstaller.ps1` sobre un paquete construido.
Usan PostgreSQL y carpetas temporales, puertos distintos de 5432/5000 y bases `controlplus_test_*`; no instalan servicios
ni abren la base real de la tienda. La validación y sus resultados se registran al cerrar la entrega.
