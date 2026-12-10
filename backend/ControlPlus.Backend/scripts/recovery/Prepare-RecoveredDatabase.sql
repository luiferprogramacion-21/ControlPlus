-- SOLO sobre la candidata restaurada: invalida sesiones anteriores y registra la recuperacion.
BEGIN;
UPDATE seguridad.usuario
SET sello_seguridad=replace(gen_random_uuid()::text,'-',''),
    sello_concurrencia=replace(gen_random_uuid()::text,'-',''),
    fecha_modificacion=CURRENT_TIMESTAMP, version=version+1;
UPDATE caja.sesion_operador SET estado='CERRADA',fecha_fin=CURRENT_TIMESTAMP,
    motivo_cierre='Recuperacion de la operacion desde una copia de respaldo'
WHERE estado='ACTIVA';
-- En otro computador deben revisarse los discos y carpetas antes de reactivar las copias.
UPDATE configuracion.destino_respaldo SET activo=false,version=version+1 WHERE {{NEW_COMPUTER}} AND activo;
INSERT INTO auditoria.evento_auditoria
(id,instalacion_id,fecha_hora,accion,entidad,resultado,motivo,datos_nuevos,correlacion_id)
SELECT uuidv7(),id,CURRENT_TIMESTAMP,'RECUPERAR_OPERACION','Instalacion','EXITOSA',
 'Recuperacion local confirmada por un Administrador de Windows',
 jsonb_build_object('recoveryId','{{RECEIPT_ID}}','newComputer',{{NEW_COMPUTER}},'sessionsInvalidated',true),
 '{{RECEIPT_ID}}'::uuid
FROM configuracion.instalacion WHERE activo ORDER BY fecha_instalacion LIMIT 1;
COMMIT;
