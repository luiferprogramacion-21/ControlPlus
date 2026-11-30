# Prueba de usabilidad por rol (auditoría general)

Plan del usuario del 30 de noviembre de 2026: se observa a **personal elegido al azar** mientras hace su **trabajo
normal** en la tienda, con ventas reales. Se mide qué tan usable es ControlPlus para Cajero, Supervisor y
Administrador. Esta prueba cubre `ISO-AUD-004` y el requisito `QR-USE-001` de la auditoría ISO, sobre las
normas ISO/IEC 25019 (calidad en uso) y 25023 (medidas).

## Materiales

- `usabilidad-hoja-imprimible.html`: se abre en el navegador y se imprime con Ctrl + P. Tiene una hoja por rol
  (1 Cajero, 2 Supervisor, 3 Administrador), con las tareas, el cuestionario SUS y tres preguntas abiertas.
- Un reloj o el cronómetro del celular.

## Cómo se hace

1. Elegir al azar a las personas. Lo ideal es al menos **3**, con todos los roles que existan en la tienda.
2. Darle a cada persona la hoja de su rol y anotar **P1, P2, P3…**, nunca su nombre.
3. Observar mientras trabaja. **No ayudar**, salvo que lo pida o lleve más de 2 minutos trabada. Cada ayuda se
   anota.
4. En cada tarea que ocurra se anota:
   - el resultado (**Sola**, **Con ayuda** o **No**);
   - el tiempo;
   - los errores (algo que hizo mal y corrigió);
   - las ayudas (cada vez que preguntó o alguien le indicó).

   Si la tarea no se presentó en el día, se marca **No ocurrió** y no cuenta.
5. Al terminar, la persona llena el cuestionario (10 afirmaciones del 1 al 5) y las preguntas abiertas.
6. El usuario entrega las hojas a Claude (foto o datos escritos). Claude calcula los resultados y los registra en
   `ISO-AUD-004`, siempre como P1, P2…

Las contraseñas de los empleados nunca se comparten con el agente.

## Criterios de aprobación (fijados antes de medir)

| Medida | Cómo se calcula | Criterio |
| --- | --- | --- |
| Eficacia | Tareas hechas **Sola** ÷ tareas que ocurrieron | Al menos **80 %** |
| Tareas críticas | Vender en efectivo y cerrar la caja | Ninguna con resultado **No** |
| Eficiencia en la venta | Tiempo de una venta en efectivo de 1 a 3 productos, desde el primer producto hasta confirmar | Hasta **60 segundos** (mediana) |
| Eficiencia en el cierre | Tiempo de contar y cerrar la caja | Hasta **5 minutos** |
| Satisfacción (SUS) | Promedio de la nota SUS de todas las personas | Al menos **68** (aceptable); **80** o más es bueno |
| Ayuda | Ayudas por persona | Se informa; cada ayuda repetida se revisa como posible mejora |

## Cómo se calcula la nota SUS

Por cada persona:

1. En las afirmaciones **impares** (1, 3, 5, 7 y 9), se resta 1 a la respuesta.
2. En las **pares** (2, 4, 6, 8 y 10), se resta la respuesta de 5.
3. Se suman los diez resultados y se multiplica por **2,5**. Queda una nota de 0 a 100.

La nota de la prueba es el promedio de todas las personas.

## Resultados

Se registran en `iso-square-audit-20261127.md`, hallazgo `ISO-AUD-004`, con:

- personas por rol;
- eficacia;
- tiempos;
- nota SUS;
- tareas con ayuda;
- comentarios.

Lo que salga como dificultad repetida se convierte en un hallazgo con su corrección o se acepta con su motivo.
