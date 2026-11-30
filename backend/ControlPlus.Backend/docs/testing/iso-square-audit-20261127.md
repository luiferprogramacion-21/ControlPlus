# Auditoría ISO IEC SQuaRE de ControlPlus

## Línea base del 27 de noviembre de 2026

Esta auditoría inicia la evaluación continua de ControlPlus con las normas ISO/IEC 25010:2023,
ISO/IEC 25019:2023, ISO/IEC 25030:2019, ISO/IEC 25040:2024 e ISO/IEC 25023:2016. Su objetivo
es separar tres estados: cumplimiento acreditado, cumplimiento parcial y falta de evidencia. La falta
de una medición no se presenta como un defecto del sistema, pero permanece abierta hasta obtener una
evidencia reproducible.

El alcance de esta primera revisión quedó confirmado en el commit de código `1bfad86` y se concilió después
con la evidencia operativa y el código integrados hasta `351f988`. Al iniciar existían
modificaciones concurrentes en reportes, documentos PDF, datos del establecimiento y el instalador;
se conservaron y luego quedaron confirmadas por su responsable en ese commit. Esta auditoría no las
preparó como propias. No se accedió a la base persistente `controlplus`, no se aplicaron migraciones y
no se solicitaron ni registraron secretos.

## Método de evaluación

La evaluación sigue el orden operativo de la familia SQuaRE:

1. ISO/IEC 25030: identificar necesidades, requisitos, contexto, medida y criterio de aceptación.
2. ISO/IEC 25010: clasificar la calidad técnica del producto en sus nueve características.
3. ISO/IEC 25019: evaluar el resultado del uso por Cajero, Supervisor y Administrador.
4. ISO/IEC 25023: obtener medidas cuantitativas repetibles.
5. ISO/IEC 25040: conservar alcance, evidencia, hallazgos, correcciones y conclusiones.

ISO/IEC 25023:2016 continúa siendo la edición publicada, pero está en revisión y será sustituida
por ISO/IEC 25000-23.2. Mientras se publica la nueva edición, esta auditoría usa medidas de 25023:2016
y añade medidas propias para cubrir el modelo de nueve características de 25010:2023.

## Evidencia de la línea base

| Evidencia | Resultado | Alcance y límite |
| --- | --- | --- |
| `dotnet build ControlPlus.Backend.slnx -m:1 /warnaserror` con artefactos aislados | Aprobado, 0 advertencias y 0 errores | El intento normal quedó bloqueado por un `testhost` ajeno; la repetición usó `%TEMP%/ControlPlus-IsoAudit-*` sin detenerlo |
| Pruebas .NET con `Category!=Integration` | 402/402 aprobadas: Domain 100, Infrastructure 49, API 253 | No incluye PostgreSQL ni migraciones |
| `npx ng test --watch=false` | 862/862 aprobadas en 92 archivos sobre `351f988` | Pruebas de componentes y servicios Angular; no sustituye la observación de usuarios reales |
| `npx ng build` | Aprobado sin advertencias de presupuesto sobre `351f988` | La línea base tenía advertencias en `cash.scss` (+356 bytes) y `sales.scss` (+856 bytes); ambas se corrigieron sin cambiar la pantalla, según `ISO-AUD-006` |
| `dotnet list ... package --vulnerable --include-transitive` | 0 paquetes vulnerables en los 7 proyectos | Consulta contra NuGet; refleja los avisos publicados en ese momento |
| `npm audit --omit=dev` | 0 vulnerabilidades en 15 dependencias de producción | La aplicación instalada no incluía el hallazgo de la herramienta de desarrollo |
| `npm audit` completo | 0 vulnerabilidades después de actualizar Angular a 22.2.5 y Vite a 8.3.5 | Antes de la corrección detectó 1 aviso alto y 1 bajo en dependencias de desarrollo |
| CI de `1bfad86` | Aprobado, ejecución `46020622376` | Frontend, backend sin base, backend con PostgreSQL 18 y navegador aprobados |
| CI del código vigente en `351f988` | Aprobado, ejecución `46056425621` | Los cuatro trabajos aprobaron: frontend, backend sin base, backend con PostgreSQL 18 y navegador |
| SonarQube de `b0a4962` | Quality Gate OK, cobertura nueva 85,0 %, duplicación nueva 0,90667 %, 0 infracciones nuevas | Medición histórica anterior a los cortes del 28 y 30 de noviembre |
| Playwright del commit `351f988` | Trabajo de navegador aprobado en el CI final | Acredita los recorridos vigentes del repositorio contra una API y PostgreSQL descartables |
| Simulacro real de recuperación del 27 de noviembre | `RECOVERY_DRILL_OK`: restauración en 1 minuto y copia de 23 minutos de antigüedad, ambas dentro de la meta de 30 minutos | La copia cifrada coincidió con 39 migraciones, 26 productos, 103 ventas y la última venta; la base temporal se eliminó y no se reemplazó `controlplus`. No acredita todavía la instalación en otro equipo |
| OWASP ZAP 2.17 contra una API y una base `controlplus_test_*` aisladas | Escaneo pasivo, API Scan anónimo y API Scan con sesión de Cajero, Supervisor y Administrador: unas 420.000 solicitudes. Tres fallas reales corregidas (CSP ausente, carácter nulo y textos largos en permisos), un riesgo residual y seis falsos positivos o alertas informativas | Véase `ISO-AUD-008` y `docs/testing/zap-audit-20261127.md`. No incluye prueba manual de penetración ni reglas de negocio |
| Pruebas reales en la tienda aprobadas por el usuario | Turno compartido, identificación del operador, cajón en cobro y abono, cierre propio autorizado, impresión térmica y desbloqueo con carné/lector | Acredita dispositivos y flujos en el entorno real; no equivale a una sesión de aceptabilidad observada con empleados de los tres roles |
| Prueba del usuario en la tienda del 28 de noviembre, con Windows y ControlPlus al 125 % | El punto de venta cortaba el cliente y obligaba a deslizar la tabla para quitar productos; además, Edge mostraba la pantalla anterior después de instalar | Véanse `ISO-AUD-009` e `ISO-AUD-010`. Se reprodujo y verificó con Edge (Playwright, canal `msedge`) a 1.534 × 888 al 100 %, 115 %, 125 % y 150 %, con datos simulados y sin servidor ni base |

## Matriz ISO IEC 25010 de calidad del producto

| Característica | Evidencia actual | Estado | Acción siguiente |
| --- | --- | --- | --- |
| Adecuación funcional | Pruebas de dominio, API, Angular y recorridos E2E; el CI de `351f988` aprobó PostgreSQL 18 y navegador | Parcialmente acreditada | Mantener la trazabilidad entre requisitos, flujos secundarios/terciarios y pruebas de regresión |
| Eficiencia de desempeño | 100 búsquedas, 100 ventas y 100 cierres en API local | Objetivo cumplido en la muestra de un cliente | Véanse los percentiles y límites en ISO-AUD-003 |
| Compatibilidad | Build local Windows, CI Linux, Chromium y Edge (`ISO-AUD-009`), impresora térmica, cajón y lector comprobados en la tienda; la pantalla nueva se carga al instalar (`ISO-AUD-010`) | Parcialmente acreditada | Ensayar la instalación/recuperación en otro equipo cuando exista uno disponible |
| Capacidad de interacción | Pruebas Angular y Playwright, flujos reales aprobados por el usuario en la tienda y punto de venta usable a 100 %, 115 %, 125 % y 150 % (`ISO-AUD-009`) | Parcialmente acreditada | Ejecutar, junto con la auditoría general, tareas observadas con empleados Cajero, Supervisor y Administrador, y registrar ayuda, errores y tiempo (`ISO-AUD-004`) |
| Fiabilidad | Pruebas transaccionales y simulacro real de respaldo con RPO/RTO dentro de 30 minutos | Parcialmente acreditada | Ensayar recuperación en otro equipo y fallos controlados de servicio/energía sin tocar la base real |
| Seguridad | JWT, permisos efectivos, bloqueo de cuentas, auditoría, encabezados HTTP con CSP, auditoría de dependencias sin vulnerabilidades conocidas y OWASP ZAP por rol sin errores 500 ni alertas altas o medias abiertas, salvo el riesgo aceptado de estilos en línea | Parcialmente acreditada | Actualizar SonarQube, ampliar pruebas negativas de sesiones y decidir el endurecimiento de `style-src` |
| Mantenibilidad | Arquitectura por capas, build con advertencias como error, 402 pruebas .NET, presupuestos de estilos corregidos y Quality Gate previo | Acreditada con observaciones | Actualizar SonarQube sobre el código vigente |
| Flexibilidad | Configuraciones de negocio, migraciones controladas y operación local | Parcialmente acreditada | Probar cambio de configuración, reinstalación y operación sin Internet con criterios medibles |
| Seguridad frente a daños | Invariantes financieros, auditoría, idempotencia y correcciones que conservan originales | Parcialmente acreditada | Crear una matriz de riesgos monetarios e inventario con severidad, prevención y recuperación |

## Calidad en uso ISO IEC 25019

| Característica | Evidencia | Estado |
| --- | --- | --- |
| Beneficio obtenido | Los recorridos E2E completan venta, crédito, caja, apartado, compra y correcciones; además se aprobaron flujos de caja, impresión y carné en la tienda | Parcialmente acreditada; falta medir frecuencia, tiempo y éxito con cada rol real |
| Ausencia de riesgo | Permisos, bloqueos, transacciones, historial e idempotencia | Parcialmente acreditada; falta la matriz consolidada de riesgos y consecuencias |
| Aceptabilidad | Pruebas automáticas y aprobación del usuario de varios flujos en la tienda | Parcialmente acreditada; la observación de empleados de los tres roles se hará junto con la auditoría general (`ISO-AUD-004`) |

## Requisitos medibles ISO IEC 25030 y 25023

La siguiente plantilla es obligatoria para nuevos requisitos de calidad y para convertir reglas ya
existentes en criterios auditables:

| Campo | Contenido requerido |
| --- | --- |
| Identificador | `QR-<módulo>-<número>` estable |
| Necesidad | Resultado que necesita el negocio o el usuario |
| Contexto | Rol, equipo, datos, estado de caja, red y base utilizados |
| Característica | Característica y subcaracterística ISO relacionada |
| Medida | Fórmula, unidad, tamaño de muestra y tratamiento de errores |
| Criterio | Umbral de aprobación definido antes de ejecutar la prueba |
| Evidencia | Prueba, TRX, LCOV, captura, traza o registro reproducible |
| Resultado | Cumple, no cumple, parcial o no evaluado |
| Corrección | Cambio vinculado y prueba de regresión |

Estado de medición de los requisitos iniciales:

| Identificador | Requisito propuesto | Estado |
| --- | --- | --- |
| QR-PERF-001 | El 95 % de las búsquedas de producto responde en hasta 1 segundo bajo un volumen y equipo definidos | Cumplido en la muestra local de 100 productos y un cliente, con p95 de 31,16 ms |
| QR-REL-001 | Ninguna operación financiera confirmada queda parcialmente persistida ante un fallo controlado | Ver la [matriz de integridad financiera y el ensayo de reinicio](integridad-financiera.md) |
| QR-SEC-001 | Toda respuesta HTTP incluye protecciones básicas contra inferencia de tipo, marcos y capacidades no usadas | Corregido y probado en una respuesta correcta y una solicitud no autorizada |
| QR-SEC-002 | Las dependencias de producción y construcción no tienen vulnerabilidades conocidas por NuGet o npm | Cumple en la consulta del 27 de noviembre de 2026 |
| QR-SEC-003 | El escaneo de OWASP ZAP con la política media, sin sesión y con cada rol, no provoca errores 500 ni deja alertas altas o medias sin corregir, aceptar o descartar con motivo | Cumple tras las correcciones de `ISO-AUD-008`; el riesgo de `style-src 'unsafe-inline'` queda aceptado provisionalmente |
| QR-USE-001 | Cada rol completa sus tareas críticas sin ayuda y dentro del tiempo acordado | Parcial: el usuario aprobó flujos reales en la tienda; la medición con empleados de los tres roles se hará junto con la auditoría general |
| QR-REC-001 | Un respaldo se restaura en un tiempo máximo acordado sin pérdida de la muestra verificada | Cumple en el simulacro del 27 de noviembre: recuperación 1/30 minutos y antigüedad 23/30 minutos; queda pendiente otro equipo |
| QR-USE-002 | En el punto de venta, con el tamaño de pantalla que use la tienda (100 % a 150 %), el cliente, la X para quitar cada producto, Cobrar y Confirmar se alcanzan sin deslizar la tabla a los lados | Cumple a 100 %, 115 % y 125 % con el menú plegado o abierto, y a 150 % bajando la pantalla; a 140 % con el menú abierto la X sigue visible, pero el Subtotal de cada línea se ve deslizando (`ISO-AUD-009`) |

## Hallazgos y correcciones

### ISO-AUD-001 trazabilidad dispersa

- Clasificación: ISO/IEC 25030 e ISO/IEC 25040.
- Estado inicial: no existía una matriz única que relacionara normas, evidencia, brechas y correcciones.
- Corrección: este documento establece la línea base, el método, la plantilla y los identificadores.
- Estado: corregido documentalmente; la matriz debe mantenerse en cada corte.

### ISO-AUD-002 encabezados de protección del navegador ausentes

- Clasificación: seguridad, ISO/IEC 25010:2023.
- Evidencia: la canalización configuraba HTTPS y límites de solicitudes, pero no enviaba encabezados base.
- Corrección: se añadieron `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`,
  `Referrer-Policy: no-referrer` y una política que deshabilita cámara, micrófono y geolocalización.
- Límite: no se añadió una política CSP sin validar primero Angular, impresión y recursos de la pantalla.
  La CSP se añadió después, con la auditoría ZAP (`ISO-AUD-008`, hallazgo `ZAP-PAS-001`).
- Prueba: `SecurityHeadersTests.Responses_IncludeBaselineBrowserSecurityHeaders`, incluida en las 402 pruebas
  .NET sin integración aprobadas; verifica una respuesta `200` y una `401` de la política global.
- Estado: corregido y validado localmente.

### ISO-AUD-003 rendimiento de búsqueda, venta y cierre

- Clasificación: eficiencia de desempeño, ISO/IEC 25010:2023 e ISO/IEC 25023:2016.
- El 27 de noviembre se midió la API en Windows, compilada en Release, con PostgreSQL 18 temporal en el mismo equipo. El árbol partía de `ae94001` e incluía cambios locales de seguridad. El catálogo contenía 100 productos. Un cliente ejecutó un ciclo de calentamiento y luego 100 ciclos en serie. En cada ciclo se verificaron el producto recuperado, la venta en efectivo y el efectivo esperado al cierre.
- Criterio fijado antes de medir: al menos 95 de 100 respuestas correctas por operación en un máximo de 1.000 ms. El p95 corresponde al valor número 95 al ordenar las 100 duraciones.

| Operación de API | Mediana (ms) | p95 (ms) | Máximo (ms) | Correctas en hasta 1 s |
|---|---:|---:|---:|---:|
| Buscar producto | 20,21 | 31,16 | 40,38 | 100/100 |
| Registrar venta en efectivo | 42,15 | 58,74 | 82,76 | 100/100 |
| Cerrar caja | 48,66 | 63,70 | 68,29 | 100/100 |

El hallazgo queda cerrado para este escenario local. La concurrencia entre cajas, los catálogos de mayor tamaño y el tiempo percibido en pantalla o durante la impresión quedan fuera de esta muestra. Para repetirla, ejecutar `py -3 scripts/performance/measure-isolated.py` desde la raíz del repositorio en Windows con PostgreSQL 18 y el SDK .NET 10. El script crea y retira su clúster temporal.

### ISO-AUD-004 aceptabilidad sin usuarios reales

- Clasificación: aceptabilidad, ISO/IEC 25019:2023.
- Evidencia inicial: existían pruebas Angular y E2E, pero no observación documentada en la tienda.
- Evidencia posterior: el usuario aprobó turno compartido, identificación de operador, apertura del cajón,
  cierre propio autorizado, impresión térmica y desbloqueo con carné y lector en el entorno real.
- Estado: parcialmente acreditado.
- Plan del usuario del 28 de noviembre de 2026: la sesión observada con empleados de los tres roles se hace
  **junto con la auditoría general**, con una hoja de tareas por rol para anotar tiempo, errores, ayuda y
  satisfacción. Los empleados usan sus propias contraseñas, que no se comparten con el agente.

### ISO-AUD-005 evidencia publicada desactualizada

- Clasificación: evaluación y medición, ISO/IEC 25040 e ISO/IEC 25023.
- Evidencia inicial: el SonarQube disponible entonces correspondía a `b0a4962`; en cambio, el CI de `351f988`
  aprobó los trabajos actuales de PostgreSQL 18 y Playwright.
- El análisis del 28 de noviembre sobre `9be8d8e` terminó con Quality Gate fallido. La cobertura nueva fue 76,6 % (mínimo 80 %), con un hallazgo de mantenibilidad en proveedores y duplicación nueva del 0,27 %. El analizador todavía no importaba la cobertura del recorrido Python.
- Se corrigió la asignación repetida del arreglo en proveedores y se incorporó la generación e importación del XML de coverage.py. En la validación local pasaron las 300 operaciones y el script obtuvo 87 % de cobertura combinada de líneas y ramas. El 30 de noviembre se verificó el análisis de `ab0e6eb`: Quality Gate OK, cobertura nueva 80,0 %, duplicación nueva 0,24978 % y cero hallazgos nuevos. Pasaron las 1.039 pruebas .NET. ISO-AUD-005 cerrado para ese commit.

### ISO-AUD-006 presupuestos de estilos

- Clasificación: eficiencia y mantenibilidad, ISO/IEC 25010:2023.
- Evidencia: `cash.scss` supera el presupuesto por 356 bytes y `sales.scss` por 856 bytes.
- Corrección (27 de noviembre de 2026): cada hoja se dividió en dos archivos que el componente carga en el mismo
  orden (`cash.scss` + `cash-panels.scss`, `sales.scss` + `sales-checkout.scss`), cortando entre reglas completas.
  Se comprobó que las dos partes juntas son idénticas al archivo anterior, así que la apariencia no cambia; no se
  aumentó el presupuesto.
- Validación: build de producción sin advertencias de presupuesto y Angular 860/860.
- Estado: corregido y validado localmente.

### ISO-AUD-007 Vite vulnerable en la cadena de desarrollo

- Clasificación: seguridad y mantenibilidad, ISO/IEC 25010:2023.
- Evidencia inicial: `npm audit` detectó 1 aviso alto y 1 bajo en dependencias de desarrollo;
  Vite 8.3.0 era transitivo de `@angular/build` 22.2.4. Las 15 dependencias de producción
  conservaron 0 vulnerabilidades.
- Corrección: se fijó la familia Angular en 22.2.5, que resuelve Vite 8.3.5, y se regeneró
  `package-lock.json` sin opciones `--force` ni `--legacy-peer-deps`.
- Validación: `npm audit` completo con 0 vulnerabilidades, Angular 858/858 y build de producción aprobado.
- Estado: corregido y validado localmente.

### ISO-AUD-008 escaneo de seguridad con OWASP ZAP

- Clasificación: seguridad (confidencialidad, integridad y resistencia), ISO/IEC 25010:2023, e ISO/IEC 25040.
- Método:
  - `scripts/security/zap/Invoke-ZapAudit.ps1` crea un PostgreSQL temporal en `%TEMP%` con la base
    `controlplus_test_<id>` y publica la API en modo `Production` en un puerto libre;
  - corre cinco fases: pasivo, API Scan anónimo guiado por el OpenAPI y API Scan con la sesión de Cajero,
    Supervisor y Administrador;
  - borra todo al terminar.

  No tocó `controlplus`, el servicio de la tienda ni el puerto 5000. Las contraseñas se generaron en memoria
  y no se registraron.
- Evidencia:
  - unas 420.000 solicitudes, con informes en `%USERPROFILE%\ControlPlus-Evidence\Zap-*`, fuera del
    repositorio;
  - sin sesión, todo lo protegido respondió 401 y el límite de inicio de sesión respondió 429;
  - con sesión, el Cajero recibió 42.195 respuestas 403, el Supervisor 22.949 y el Administrador casi
    ninguna.
- Hallazgos corregidos:
  - `ZAP-PAS-001`: faltaba la política CSP;
  - `ZAP-ACT-001`: el carácter nulo en el inicio de sesión respondía 500;
  - `ZAP-ACT-002`: los textos más largos que la base al crear permisos respondían 500 (12 casos).
- Riesgo residual: `ZAP-PAS-002`, `style-src 'unsafe-inline'`, que piden Angular y las impresiones.
  Aceptado provisionalmente, con el endurecimiento por `nonce` como opción posterior.
- Falsos positivos: Path Traversal en la abreviatura de categoría y cinco alertas informativas, cada una con
  su motivo en `docs/testing/zap-audit-20261127.md`.
- Pruebas: `SecurityHeadersTests`, `NullCharacterRequestTests` y
  `SecurityApiFlowTests.PermissionAndRoleTexts_LongerThanTheirColumns_AreRejectedWithBadRequest`. El CI
  comprueba además que `index.html` no traiga scripts en línea.
- Validación: la repetición de las fases pasiva y Administrador (`Zap-20261128T001757Z-cdaf…`) terminó con
  0 errores 500 y sin errores en la API, en 104.759 respuestas. Solo quedaron el riesgo residual y el falso
  positivo ya explicados.
- Estado: corregido y validado en el entorno aislado.

### ISO-AUD-009 punto de venta con tamaño grande

- Clasificación: capacidad de interacción (operabilidad y protección frente a errores del usuario),
  ISO/IEC 25010:2023, y satisfacción, ISO/IEC 25019:2023.
- Evidencia: el 28 de noviembre de 2026 el usuario probó en la tienda con Windows al 125 % y ControlPlus al
  125 %. En la práctica la aplicación queda con unos 1.229 × 710 puntos.
  - Problemas reportados por el usuario: el carrito pedía un alto mínimo de 260 px y una tabla de 760 px de
    ancho, así que el cliente quedaba cortado abajo y había que deslizar la tabla para llegar a la X.
  - Problema encontrado al reproducirlo: a 150 % el Resumen con **Cobrar** quedaba fuera de la pantalla, sin
    poder bajar con el ratón; solo servía F9. En el cobro, **Confirmar** quedaba escondido.
  - Medición antes de corregir: tabla deslizada 42 px con el menú plegado y 210 px con el menú abierto, y el
    cliente 22 px por debajo del borde.
- Corrección (`2b390eb`, `752316b` y `6042d45`), conservando la maqueta salvo lo que pidió el usuario:
  - el carrito se encoge hasta 132 px y se desplaza por dentro;
  - la tabla no tiene ancho mínimo fijo y se compacta si la venta queda angosta;
  - la X queda fija a la derecha;
  - si no cabe todo, la venta y el cobro se desplazan como página;
  - por pedido del usuario, el cliente pasó al Resumen, encima de **Cobrar**;
  - por pedido del usuario, se quitaron el texto «Cliente (opcional…)» y la franja vacía a la derecha de la
    tabla;
  - por pedido del usuario, el cobro se simplificó como en la maqueta 07: botones grandes para el medio de pago
    y **Efectivo recibido** junto al **Cambio**.
- Validación:
  - reproducción automatizada con Edge a 1.534 × 888, con datos simulados, al 100 %, 115 %, 125 %, 140 % y
    150 %, con el menú plegado y abierto, en venta, cobro en efectivo, Nequi y pago mixto;
  - después de corregir: tabla sin deslizamiento y X visible en todos los casos; cliente, Cobrar y Confirmar
    visibles o alcanzables bajando la pantalla; lista de sugerencias completa;
  - Angular 862/862, .NET sin integración 431/431 y CI verde en los cuatro trabajos (ejecuciones
    `46163574254`, `46165808339` y `46168678402`).
- Límite: a 140 % con el menú abierto la tabla todavía no cabe a lo ancho. La X sigue visible y el Subtotal
  de cada línea se ve deslizando o en el Resumen; plegando el menú cabe todo.
- Estado: corregido y aprobado por el usuario en la tienda el 28 de noviembre de 2026: venta sin franja ni texto
  del cliente, cobro en efectivo con el cambio al lado, Nequi o transferencia y pago mixto. El mismo día confirmó una
  venta real con la impresora térmica y el cajón conectados: ambos funcionaron correctamente.

### ISO-AUD-010 la pantalla anterior seguía apareciendo después de instalar

- Clasificación: compatibilidad e instalabilidad (flexibilidad), ISO/IEC 25010:2023.
- Evidencia: el 28 de noviembre de 2026, después de instalar `2b390eb` con CI verde, el usuario seguía viendo
  la versión anterior.
  - El servicio tenía los archivos nuevos: el estilo nuevo estaba en `wwwroot`, con fecha de las 11:23.
  - El servidor entregaba `index.html` sin `Cache-Control`. Edge lo reutilizaba por su cuenta, junto con los
    scripts viejos que tenía guardados.
  - La causa afecta a cualquier actualización, no solo a esta.
- Corrección (`752316b`, `ControlPlus.Api/Security/FrontendCaching.cs`):
  - `index.html`, la ruta de respaldo que lo devuelve, los íconos y los logos se entregan con `no-cache`: el
    navegador pregunta siempre y recibe 304 si no cambió;
  - los scripts y estilos con huella en el nombre (`main-XXXXXXXX.js`, `chunk-…`, `styles-…`) van con
    `public, max-age=31536000, immutable`, porque una versión nueva trae nombres nuevos.
- Pruebas: `FrontendCachingTests`, que levanta la API con una carpeta de pantalla temporal y comprueba la
  cabecera de `/`, `/operacion/ventas`, un script con huella y un logo, además de la regla por nombre de
  archivo. .NET sin integración pasó de 274 a 282 pruebas.
- Validación: CI verde (`46165808339`). Con esa instalación el usuario vio la pantalla nueva; se le indicó
  recargar una vez con Ctrl+F5, porque Edge aún guardaba la página anterior.
- Resultado en la tienda con `6042d45`: el usuario tenía ControlPlus abierto durante la instalación y tuvo que
  pulsar F5 para ver la versión nueva. Una pantalla abierta conserva la versión que cargó hasta recargarse.
- Corrección adicional (opción B elegida por el usuario el 28 de noviembre de 2026):
  - la pantalla compara cada minuto, y al volver a la ventana, el script principal con huella que cargó
    (`main-XXXXXXXX.js`) con el que entrega `/index.html`;
  - si cambió, muestra abajo «Hay una versión nueva de ControlPlus» con **Actualizar** (`core/update-notice.ts`);
  - nunca se recarga sola, para no interrumpir una venta;
  - en desarrollo, sin huella, no pregunta nada.
- Pruebas: `update-notice.spec.ts`, con 5 casos:
  - lectura de la huella;
  - avisa solo cuando cambia;
  - sin servicio no avisa y reintenta;
  - en desarrollo no pregunta;
  - el botón recarga solo al pulsarlo.

  Además se simuló en Edge una instalación con la pantalla abierta: el aviso apareció al volver a la ventana.
- Resultado en la tienda el 30 de noviembre de 2026 con `ab0e6eb`: el aviso no apareció.
  - En Edge, contra la versión instalada (`main-QOYED2VX.js`, solo la pantalla de ingreso), se simuló otra huella
    y el aviso sí apareció.
  - Causas probables: la ventana abierta conservaba una versión anterior al aviso, o estaba a la vista sin cambiar
    su visibilidad y se recargó antes de la revisión del minuto.
  - Ajuste: también revisa al recibir el foco. Prueba nueva en `update-notice.spec.ts` (6 casos).
- Estado: corregido en el código; falta verlo en la tienda con la próxima instalación.

## Criterio de cierre de la auditoría

Una característica solo se marcará como acreditada cuando tenga requisito, contexto, medida, umbral,
ejecución reproducible y evidencia del mismo commit. Una corrección requiere una prueba que falle antes
o demuestre la ausencia observada, pase después y no invalide las suites relacionadas. SonarQube, CI,
PostgreSQL, Playwright y pruebas con usuarios se informarán por separado para no atribuir a un nivel la
evidencia de otro.
