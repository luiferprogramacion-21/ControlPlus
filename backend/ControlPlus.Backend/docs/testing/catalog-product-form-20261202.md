# Producto, categoría y precio mínimo

Decisiones del usuario del 2 de diciembre de 2026:

- Crear una categoría desde el mismo formulario del producto, conservando sus datos.
- Cambiar a **Productos** el título de la ventana que abre el botón Categorías.
- Rechazar precios de venta y mayoristas menores de $100 y mostrar una alerta clara.
- Acompañar la guía de instalación con imágenes reales y pasos sencillos.

## Comportamiento

El botón Nueva categoría respeta `CATEGORIES.MANAGE`. La categoría se guarda con nombre y prefijo,
se añade a las opciones y queda seleccionada. Cancelar o pulsar Escape dentro de sus campos conserva
el producto. Se impiden el doble envío y el guardado del producto mientras la categoría está pendiente.
Un rechazo conserva ambos formularios y muestra el motivo del servidor.

El mínimo de $100 se aplica al precio de venta y al mayorista cuando se indique, en el formulario y en
las nuevas escrituras de la aplicación. El precio mayorista puede quedar vacío. Se mantienen los pesos
enteros que ya exigían estos contratos, los costos y las reglas de descuentos. Los datos históricos no se
modifican y no se añade una migración.

El pedido conserva su flujo de producto aún sin precio: requiere intención explícita `forPurchaseOrder`,
proveedor, permiso efectivo de pedidos y alta sin existencias ni costo inicial. Esa opción se omite cuando
es falsa para conservar la representación anterior utilizada en idempotencia.

## Pruebas locales

- Compilación .NET con `/warnaserror`: cero errores y advertencias.
- Pruebas .NET sin integración: 439 aprobadas (107 Domain, 49 Infrastructure y 283 API).
- Pruebas Angular finales: 893 aprobadas, en 93 archivos.
- Compilación Angular de producción aprobada, sin advertencias de presupuesto.
- Pruebas nuevas de política, serialización, permisos, conservación del formulario, Escape, doble envío,
  precio 99 rechazado, precio 100 aceptado y retirada del aviso al corregir el valor.

Las pruebas PostgreSQL adicionales de Catálogo y Compras/Recepción se incluyen para el CI. El fixture
local exige el puerto 5432; no se modifica ese guard ni se utiliza la base de la tienda para ejecutarlas.
La revisión en Chrome usa otro PostgreSQL, puertos y base descartables; no instala servicios.

La preparación compartida de Ventas crea `SALE-ZERO` con precio 100 por la API y después fija cero
directamente en su base de prueba. Así representa un producto histórico sin precio para comprobar
que no se puede vender, sin pedir al alta nueva que acepte un precio ahora prohibido. El primer CI
(`47197552960`) detectó esa preparación anterior en 68 casos; las otras tres tareas terminaron bien.

El recorrido final en Chrome terminó con `CATALOG_BROWSER_QA_OK` y limpieza confirmada. Verificó el
título Productos, aviso inmediato de precio 50, conservación al cancelar, creación y selección reales
de categoría, rechazo directo del servidor para precios 0/1/99 y mayorista 99 sin añadir productos,
mayorista 50 rechazado y vacío permitido, y producto final de precio 100 con su categoría correcta.
No se registraron errores JavaScript ni respuestas inesperadas. Se inspeccionaron capturas de escritorio
y de 390 píxeles de ancho; el bloque nuevo no desborda y los botones siguen accesibles.
Los archivos de la prueba corresponden a la API SHA-256
`9ca94c373073c5aa3cba0111524e62583dbda04ac0685a0fbaddea0185d34a4d`
y a `main-X3BQKQ5N.js`. El clúster y la API temporales quedaron detenidos y retirados.

## Guía ilustrada

La guía usa las cuatro pantallas del asistente, una por página, y una página final de comprobaciones.
Se inspeccionaron las cinco páginas renderizadas. La plantilla, encabezados, pies y numeración se
conservaron; los datos de las capturas son ejemplos y las contraseñas permanecen ocultas.
