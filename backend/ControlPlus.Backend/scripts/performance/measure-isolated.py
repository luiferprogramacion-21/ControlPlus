"""Windows: python scripts/performance/measure-isolated.py (PostgreSQL 18 y .NET 10)."""
import argparse
import http.client
import json
import math
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
PG = Path(os.environ["ProgramFiles"]) / "PostgreSQL/18/bin"


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def measure(api, key, password, restart_test=None):
    headers = {"Content-Type": "application/json"}

    def request(path, body=None, extra=None):
        data = json.dumps(body).encode() if body is not None else None
        start = time.perf_counter()
        api.request("POST" if data else "GET", "/api/" + path, data, headers | (extra or {}))
        response = api.getresponse()
        raw = response.read()
        ms = (time.perf_counter() - start) * 1000
        if response.status not in (200, 201):
            raise RuntimeError(f"{path}: HTTP {response.status}")
        return json.loads(raw), ms

    request("auth/setup", dict(establishmentName="Prueba", installationCode="PERF",
            installationSerial="001", terminalCode="POS", terminalName="Prueba",
            userName="admin.perf", displayName="Prueba", password=password),
            {"X-ControlPlus-Master-Key": key})
    auth, _ = request("auth/login", dict(userName="admin.perf", password=password))
    headers["Authorization"] = "Bearer " + auth["accessToken"]
    request("cash/register", dict(code="CAJA", name="Prueba"))
    cat, _ = request("categories", dict(name="Prueba", abbreviation="PRU"))
    units, _ = request("measurement-units")
    unit = next(u["id"] for u in units if u["code"] == "UNIDAD")
    ids = []
    for i in range(1 if restart_test else 100):
        product, _ = request("products", dict(categoryId=cat["id"], measurementUnitId=unit,
            generateBarcode=True, name=f"Articulo PERF{i:03}", retailPrice=5000,
            minimumStock=0, initialQuantity=10, initialUnitCost=3000),
            {"Idempotency-Key": str(uuid.uuid4())})
        ids.append(product["id"])

    if restart_test:
        request("cash/shifts", dict(initialAmount=10000, mode="INDIVIDUAL"))
        body = dict(lines=[dict(productId=ids[0], quantity=1, priceType="MINORISTA")],
                    payments=[dict(methodCode="EFECTIVO", appliedAmount=5000, receivedAmount=5000)])
        idem = {"Idempotency-Key": str(uuid.uuid4())}
        return restart_test(request, body, idem, ids[0])

    samples = {"busqueda": [], "venta": [], "cierre": []}
    for cycle in range(-1, 100):
        i = cycle % 100
        result, search = request(f"products?search=PERF{i:03}")
        if not any(p["id"] == ids[i] for p in result["items"]):
            raise RuntimeError("La búsqueda no devolvió el producto esperado")
        request("cash/shifts", dict(initialAmount=10000, mode="INDIVIDUAL"))
        sale, sale_ms = request("sales", dict(lines=[dict(productId=ids[i], quantity=1,
            priceType="MINORISTA")], payments=[dict(methodCode="EFECTIVO", appliedAmount=5000,
            receivedAmount=5000)]), {"Idempotency-Key": str(uuid.uuid4())})
        rec, _ = request("cash/reconciliation")
        counts = [dict(paymentMethodId=m["paymentMethodId"], countedAmount=m["expectedAmount"])
                  for m in rec["paymentMethods"] if m["affectsCash"]]
        if sale["total"] != 5000 or sum(m["countedAmount"] for m in counts) != 15000:
            raise RuntimeError("El efectivo esperado no coincide con la venta")
        close, close_ms = request(f"cash/shifts/{rec['shiftId']}/close",
            dict(version=rec["shiftVersion"], paymentMethods=counts))
        if close["totalDifference"] != 0:
            raise RuntimeError("Cierre con diferencia")
        if cycle >= 0:
            for values, elapsed in zip(samples.values(), (search, sale_ms, close_ms)):
                values.append(elapsed)
    for name, values in samples.items():
        ordered = sorted(values)
        print(name, "n=100", *(f"p{p}={ordered[math.ceil(len(values)*p/100)-1]:.2f}ms"
            for p in (50, 95, 100)), f"en_objetivo={sum(ms <= 1000 for ms in values)}")
    return all(sum(ms <= 1000 for ms in v) >= 95 for v in samples.values())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--restart-test', action='store_true')
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="ControlPlus-perf-") as temp:
        directory = Path(temp)
        data = directory / "pg"
        dbport, apiport = free_port(), free_port()
        dbpass = secrets.token_hex(24)
        pwfile = directory / "init.pw"
        pwfile.write_text(dbpass, encoding="ascii")
        env = os.environ | {"PGPASSWORD": dbpass, "PGUSER": "perf", "PGHOST": "127.0.0.1",
                            "PGPORT": str(dbport)}

        def run(*args):
            subprocess.run(args, cwd=ROOT, env=env, check=True)

        run(PG / "initdb", "-D", data, "-U", "perf", "-A", "scram-sha-256",
            "--pwfile", pwfile, "--encoding=UTF8", "--no-locale")
        pwfile.unlink()
        run(PG / "pg_ctl", "-D", data, "-o", f"-h 127.0.0.1 -p {dbport}",
            "-l", directory / "pg.log", "-w", "start")
        try:
            db = "controlplus_e2e_perf"
            run(PG / "createdb", db)
            connection = f"Host=127.0.0.1;Port={dbport};Database={db};Username=perf;Password={dbpass}"
            env.update(CONTROLPLUS_E2E_CONNECTION=connection, ConnectionStrings__ControlPlusDb=connection,
                ASPNETCORE_ENVIRONMENT="Testing", DOTNET_ENVIRONMENT="Testing",
                ASPNETCORE_URLS=f"http://127.0.0.1:{apiport}", HttpsRedirection__Enabled="false",
                Installation__MasterKey=secrets.token_hex(32), Jwt__SigningKey=secrets.token_hex(48),
                Backup__Enabled="false")
            run("dotnet", "run", "e2e/setup/Prepare-E2EDatabase.cs")
            publish = directory / "api"
            run("dotnet", "publish", "ControlPlus.Api", "-c", "Release", "-o", publish)
            with (directory / "api.log").open("wb") as log:
                def launch():
                    return subprocess.Popen(["dotnet", "ControlPlus.Api.dll"], cwd=publish, env=env,
                    stdout=log, stderr=subprocess.STDOUT)

                server = launch()
                api = http.client.HTTPConnection("127.0.0.1", apiport, timeout=30)

                def wait_ready():
                    for _ in range(100):
                        if server.poll() is not None:
                            raise RuntimeError("La API temporal terminó antes de iniciar")
                        try:
                            api.request("GET", "/api/health/database")
                            response = api.getresponse()
                            response.read()
                            if response.status == 200:
                                break
                        except OSError:
                            api.close()
                        time.sleep(.2)
                    else:
                        raise RuntimeError("La API temporal no está lista")

                def verify_restart(request, body, idem, product_id):
                    nonlocal server
                    def sql(statement):
                        return subprocess.check_output([PG / "psql", "-XAt", "-v", "ON_ERROR_STOP=1",
                            "-d", db, "-c", statement], env=env, text=True).strip()

                    def snapshot():
                        return sql("""SELECT (SELECT count(*) FROM ventas.venta),
                            (SELECT count(*) FROM ventas.pago_venta),
                            (SELECT count(*) FROM caja.movimiento_caja),
                            (SELECT count(*) FROM compras.movimiento_inventario),
                            (SELECT stock_actual FROM catalogo.producto WHERE id = '""" + product_id + "')")

                    def restart():
                        nonlocal server
                        server.kill()
                        server.wait(timeout=15)
                        api.close()
                        server = launch()
                        wait_ready()

                    before = snapshot()
                    # Pause this disposable sale transaction at commit until its API process dies.
                    sql("""CREATE FUNCTION ventas.pause_test_sale() RETURNS trigger LANGUAGE plpgsql AS $$
                        BEGIN PERFORM pg_advisory_xact_lock(19870421); PERFORM pg_sleep(4); RETURN NEW; END $$;
                        CREATE CONSTRAINT TRIGGER pause_test_sale AFTER INSERT ON ventas.venta
                        DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION ventas.pause_test_sale()""")
                    from concurrent.futures import ThreadPoolExecutor
                    with ThreadPoolExecutor(max_workers=1) as worker:
                        attempt = worker.submit(request, "sales", body, idem)
                        for _ in range(100):
                            if sql("SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND objid=19870421 AND granted") == "1":
                                break
                            if attempt.done():
                                attempt.result()
                            time.sleep(.05)
                        else:
                            raise RuntimeError("Sale did not reach commit")
                        server.kill()
                        server.wait(timeout=15)
                        try:
                            attempt.result(timeout=10)
                        except (ConnectionError, http.client.RemoteDisconnected):
                            pass
                        else:
                            raise RuntimeError("Interrupted sale received a response")
                    # Wait for PostgreSQL to detect the lost client and release its transaction.
                    sql("DROP TRIGGER pause_test_sale ON ventas.venta")
                    api.close()
                    server = launch()
                    wait_ready()
                    interrupted = snapshot()
                    if interrupted != before and interrupted.split("|")[0] == before.split("|")[0]:
                        raise RuntimeError("Partial sale after restart")
                    sale, _ = request("sales", body, idem)
                    committed = snapshot()
                    restart()
                    replay, _ = request("sales", body, idem)
                    rec, _ = request("cash/reconciliation")
                    difference = tuple(b-a for a,b in zip(map(int,before.split("|")),map(int,committed.split("|"))))
                    if (sale["id"] != replay["id"] or snapshot() != committed or difference != (1,1,1,1,-1)
                            or interrupted not in (before, committed) or rec["totalExpected"] != 15000):
                        raise RuntimeError("Replay changed financial state")
                    print("RESTART_INTEGRITY_OK before=", before, "interrupted=", interrupted, "after=", committed, "cash=15000")
                    return True

                try:
                    wait_ready()
                    return measure(api, env["Installation__MasterKey"], "Aa1!" + secrets.token_hex(8),
                                   verify_restart if options.restart_test else None)
                finally:
                    api.close()
                    server.terminate()
                    server.wait()
        finally:
            run(PG / "pg_ctl", "-D", data, "-m", "fast", "-w", "stop")


if __name__ == "__main__":
    raise SystemExit(0 if main() else 1)
