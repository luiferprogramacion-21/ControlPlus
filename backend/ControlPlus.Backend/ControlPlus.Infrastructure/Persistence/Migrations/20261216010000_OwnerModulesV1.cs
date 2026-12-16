using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;

namespace ControlPlus.Infrastructure.Persistence.Migrations;

[DbContext(typeof(ControlPlusDbContext))]
[Migration("20261216010000_OwnerModulesV1")]
public sealed class OwnerModulesV1 : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder) => migrationBuilder.Sql("""
        ALTER TABLE configuracion.instalacion
            ADD COLUMN creditos_pausados boolean NOT NULL DEFAULT false,
            ADD COLUMN apartados_pausados boolean NOT NULL DEFAULT false;

        DO $$
        BEGIN
            IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'controlplus_app') THEN
                GRANT UPDATE (creditos_pausados, apartados_pausados, version)
                    ON configuracion.instalacion TO controlplus_app;
            END IF;
        END $$;

        CREATE FUNCTION configuracion.validar_alta_modulo() RETURNS trigger LANGUAGE plpgsql AS $$
        DECLARE pausado boolean;
        BEGIN
            IF TG_TABLE_NAME = 'credito' THEN
                SELECT i.creditos_pausados INTO STRICT pausado
                FROM configuracion.instalacion i JOIN ventas.venta v ON v.instalacion_id = i.id
                WHERE v.id = NEW.venta_id FOR SHARE OF i;
            ELSE
                SELECT i.apartados_pausados INTO STRICT pausado FROM configuracion.instalacion i
                WHERE i.id = NEW.instalacion_id FOR SHARE;
            END IF;
            IF pausado THEN
                RAISE EXCEPTION 'Altas pausadas' USING ERRCODE = 'CP001';
            END IF;
            RETURN NEW;
        END $$;
        CREATE TRIGGER validar_alta_credito BEFORE INSERT ON ventas.credito
            FOR EACH ROW EXECUTE FUNCTION configuracion.validar_alta_modulo();
        CREATE TRIGGER validar_alta_apartado BEFORE INSERT ON ventas.apartado
            FOR EACH ROW EXECUTE FUNCTION configuracion.validar_alta_modulo();
        """);

    protected override void Down(MigrationBuilder migrationBuilder) => migrationBuilder.Sql("""
        DROP TRIGGER validar_alta_credito ON ventas.credito;
        DROP TRIGGER validar_alta_apartado ON ventas.apartado;
        DROP FUNCTION configuracion.validar_alta_modulo();
        ALTER TABLE configuracion.instalacion DROP COLUMN creditos_pausados, DROP COLUMN apartados_pausados;
        """);
}
