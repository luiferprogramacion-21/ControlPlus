# Validación del instalador nuevo de ControlPlus

Fecha: 2 de diciembre de 2026. La entrega añade el asistente de instalación para Windows x64 y el constructor
del ZIP autocontenido. No cambia reglas de negocio ni incorpora migraciones nuevas.

## Aplicación incluida

- `dotnet build ControlPlus.Backend.slnx -m:1 /warnaserror`: aprobado, cero errores y advertencias.
- `dotnet test ControlPlus.Backend.slnx --no-build --filter "Category!=Integration"`: 431 aprobadas
  (Domain 100, Infrastructure 49 y API 282), ninguna fallida u omitida.
- `npx ng test --watch=false`, desde `frontend`: 873 pruebas y 93 archivos aprobados.
- `npx ng build`, desde `frontend`: aprobado, sin advertencias de presupuesto.

## Asistente y trabajador

- Los seis archivos PowerShell del instalador pasan el parser de Windows PowerShell 5.1.
- Se renderizaron e inspeccionaron las cuatro pantallas: preparación, negocio y Administrador, acceso y
  respaldos, y resumen. Los campos y los botones se ven completos; el resumen no muestra contraseñas.
- Siete comprobaciones del formulario: negocio vacío, PIN inválido, datos válidos, clave de respaldo corta,
  respaldos diferidos válidos, carpetas faltantes y limpieza de contraseñas.
- El trabajador recibió una solicitud inválida por stdin: respondió JSON de error y salida 1, sin escribir
  detalles internos en stderr. Sus únicos parámetros públicos identifican la carpeta del paquete.
- El lanzador elige PowerShell x64. El preflight también rechaza un proceso de 32 bits antes de crear roles
  o base de datos.
- La ventana se ajusta al área disponible de Windows; en tamaño reducido el formulario y la lista de pasos
  se desplazan y los botones permanecen visibles.

## Instalación aislada

`Test-ControlPlusInstaller.ps1` terminó con `CONTROLPLUS_INSTALLER_TESTS_OK checks=102` en Windows
PowerShell 5.1, PostgreSQL 18 y una publicación autocontenida .NET 10.0.15. Se comprobó:

- Instalación desde una base nueva con las 39 migraciones del catálogo del paquete, en el orden exacto.
- Cero productos, clientes, ventas y apartados después de crear el negocio y el Administrador.
- Ingreso del Administrador y caja configurada; carpetas de respaldo diferidas.
- Reintento rechazado, con filas, esquema y credenciales de los roles sin cambios.
- Base anterior con una fila testigo conservada, sin crear roles de aplicación.
- Roles anteriores conservados con sus credenciales y privilegios, sin crear la base.
- Confirmación de contraseña inválida rechazada antes de crear roles o base; errores sin secretos.
- API y tres clústeres PostgreSQL temporales detenidos y sus carpetas eliminadas.

El primer paquete de ensayo se construyó en una copia temporal sobre la aplicación `79b9844`. Los cambios
posteriores al primer ensayo se limitan al rechazo temprano de PowerShell de 32 bits, selección de PowerShell
x64, disposición del asistente y ubicación pública del ícono. No añaden migraciones ni cambian el flujo de datos.

## Límite de la evidencia

Las pruebas se realizan en clústeres PostgreSQL 18 propios dentro de TEMP, bases `controlplus_test_*` y
puertos distintos de 5432 y 5000. No abren `controlplus`, no detienen el servicio de la tienda y no ejecutan
una instalación real del servicio en este computador. La creación del servicio, las ACL del destino, el
acceso del escritorio y el reinicio del equipo se revisan en el primer equipo nuevo donde se instale.

La prueba de usabilidad con empleados reales sigue pendiente por decisión del usuario. Esta evidencia no
la sustituye ni acredita la recuperación de datos de la tienda en otro equipo.
