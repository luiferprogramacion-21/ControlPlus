# PostgreSQL incluido y configuración de Edge

El paquete instala PostgreSQL 18 cuando no existe y conserva una instalación 18 completa que ya esté en
ejecución. El usuario pidió esta ampliación para evitar la selección manual de componentes y opciones.
También pidió impedir el aviso de guardar contraseñas del navegador.

## Dependencia verificada

- Instalador oficial EnterpriseDB, PostgreSQL 18.7-2 Windows x64, 418.909.304 bytes.
- SHA-256 oficial: `6931c6d04e57c2440bc551365958db91e79b2b041f4f221adc300a8069bb52d2`.
- Authenticode válido, firmante EnterpriseDB Corporation.
- Se consultó la ayuda del ejecutable y se cotejaron los parámetros desatendidos con
  [la documentación de EDB](https://www.enterprisedb.com/docs/supported-open-source/postgresql/installing/command_line_parameters/).
- El ejecutable aceptó el archivo de opciones y completó una extracción exclusiva en TEMP, con salida 0.
  Las herramientas extraídas confirmaron `psql (PostgreSQL) 18.7`. En ese ensayo se fijaron
  `extract-only=1` e `install_runtimes=0`: no se registraron servicios ni se crearon bases.

## Comprobaciones locales

- 18 pruebas Pester aprobadas: destino nuevo, PostgreSQL anterior válido, servicio detenido, herramientas
  incompletas, ruta diferente, directorio/registro previos, puerto ocupado, otra versión, credenciales,
  opciones y política de Edge. Las operaciones del sistema están simuladas en esas pruebas.
- Compilación .NET sin advertencias; 431 pruebas .NET sin integración aprobadas.
- 873 pruebas Angular y compilación de producción aprobadas.
- Asistente renderizado e inspeccionado en sus cuatro pantallas; validación de clave nueva y limpieza
  de contraseñas verificadas.
- La política real del equipo se consultó y confirmó `PasswordManagerEnabled=0`. Se conserva cualquier
  contraseña que estuviera guardada previamente, según
  [el comportamiento documentado de Edge](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/passwordmanagerenabled).

## Límites de la evidencia

No hay un Windows vacío o una máquina virtual habilitada disponible para el agente. La creación real del
servicio PostgreSQL, instalación del runtime de Visual C++ y reinicio del equipo nuevo deben comprobarse
en ese destino. El agente no instaló PostgreSQL sobre el servicio existente ni accedió a la base de la tienda.
El ensayo de extracción acredita binario, opciones y herramientas; no acredita la creación de servicios.

La contraseña PostgreSQL nueva se introduce y confirma en el asistente. Se escribe solo en un archivo de
opciones temporal con ACL de SYSTEM/Administradores; los registros y temporales del instalador se contienen
en la misma carpeta privada, que se retira al terminar. No se pasa la contraseña como argumento de proceso.
