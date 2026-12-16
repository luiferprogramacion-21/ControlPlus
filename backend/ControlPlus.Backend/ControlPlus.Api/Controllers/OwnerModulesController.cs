using System.ComponentModel.DataAnnotations;
using ControlPlus.Api.Security;
using ControlPlus.Application.Security.Contracts;
using ControlPlus.Domain.OfficialModel;
using ControlPlus.Domain.Security.Enums;
using ControlPlus.Infrastructure.Persistence.Official;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace ControlPlus.Api.Controllers;

[Authorize]
[Route("api/owner")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class OwnerModulesController(CurrentActorContextResolver resolver, InstallationOwner owner,
    OfficialControlPlusDbContext db, IAuthenticationService authentication) : ApiControllerBase(resolver)
{
    public sealed record Change(bool Paused, long ExpectedVersion, [Required, MaxLength(300)] string Reason,
        [Required, MaxLength(256)] string Password);
    public sealed record Pending(int Count, decimal Balance);
    private static readonly string ChangeAction = nameof(AuditAction.OwnerModuleChanged).ToUpperInvariant();

    private async Task<ActorContext?> OwnerAsync(CancellationToken ct)
    {
        var actor = await GetActorAsync(ct);
        return actor?.HighestRoleLevel == RoleLevel.Administrador && owner.Matches(actor.UserId) ? actor : null;
    }

    [HttpGet("modules")]
    public async Task<IActionResult> Overview(CancellationToken ct, [FromQuery, Range(1, 1000000)] int page = 1)
    {
        if (await OwnerAsync(ct) is null) return Forbid();
        var install = await db.Instalacion.AsNoTracking().SingleAsync(x => x.Activo, ct);
        var credits = await db.Credito.Where(x => x.Venta.InstalacionId == install.Id &&
                (x.Estado == "PENDIENTE" || x.Estado == "VENCIDO"))
            .GroupBy(x => x.Venta.InstalacionId).Select(g => new Pending(g.Count(), g.Sum(x => x.SaldoPendiente)))
            .SingleOrDefaultAsync(ct) ?? new Pending(0, 0);
        var layaways = await db.Apartado.Where(x => x.InstalacionId == install.Id &&
                (x.Estado == "ACTIVO" || x.Estado == "PAGADO"))
            .GroupBy(x => x.InstalacionId).Select(g => new Pending(g.Count(), g.Sum(x => x.SaldoPendiente)))
            .SingleOrDefaultAsync(ct) ?? new Pending(0, 0);
        const int pageSize = 20;
        var changes = db.EventoAuditoria.Where(x => x.InstalacionId == install.Id && x.Accion == ChangeAction);
        var totalChanges = await changes.CountAsync(ct);
        var history = await changes
            .OrderByDescending(x => x.FechaHora).ThenByDescending(x => x.Id)
            .Skip((page - 1) * pageSize).Take(pageSize)
            .Select(x => new { x.Id, module = x.Entidad, date = x.FechaHora, user = x.Usuario!.NombreUsuario,
                reason = x.Motivo, paused = x.DatosNuevos == "true" }).ToArrayAsync(ct);
        return Ok(new { install.Version, modules = new[] {
            new { code = "credits", paused = install.CreditosPausados, pending = credits },
            new { code = "layaways", paused = install.ApartadosPausados, pending = layaways }
        }, history, page, hasNext = (long)page * pageSize < totalChanges });
    }

    [HttpPut("modules/{module}")]
    public async Task<IActionResult> Update(string module, Change request, CancellationToken ct)
    {
        var actor = await OwnerAsync(ct);
        if (actor is null) return Forbid();
        if (module is not ("credits" or "layaways")) return NotFound();
        var password = await authentication.VerifyOwnerPasswordAsync(actor.UserId, request.Password, ct);
        if (password.IsFailure) return FromResult(password);
        var install = await db.Instalacion.SingleAsync(x => x.Activo, ct);
        var previous = module == "credits" ? install.CreditosPausados : install.ApartadosPausados;
        if (install.Version != request.ExpectedVersion || previous == request.Paused)
            return Problem(statusCode: 409, title: "El estado cambió. Revisa los datos actuales.");
        if (module == "credits") install.CreditosPausados = request.Paused;
        else install.ApartadosPausados = request.Paused;
        db.EventoAuditoria.Add(new EventoAuditoria {
            Id = Guid.CreateVersion7(), InstalacionId = install.Id, EntidadId = install.Id, UsuarioId = actor.UserId,
            FechaHora = DateTime.UtcNow, Accion = ChangeAction, Entidad = module, Resultado = "EXITOSO",
            Motivo = request.Reason.Trim(), DatosAnteriores = previous ? "true" : "false",
            DatosNuevos = request.Paused ? "true" : "false", CorrelacionId = Guid.CreateVersion7()
        });
        await db.SaveChangesAsync(ct);
        return NoContent();
    }
}
