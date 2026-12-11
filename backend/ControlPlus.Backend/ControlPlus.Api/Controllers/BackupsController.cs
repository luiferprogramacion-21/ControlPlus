using ControlPlus.Api.Authorization;
using ControlPlus.Api.Security;
using ControlPlus.Application.Backups;
using ControlPlus.Application.Security.Contracts;
using ControlPlus.Api.Recovery;
using ControlPlus.Domain.Security.Enums;
using Microsoft.AspNetCore.Mvc;
using System.ComponentModel.DataAnnotations;
using Microsoft.Extensions.Caching.Memory;

namespace ControlPlus.Api.Controllers;

/// <summary>Soporte y continuidad: respaldos de Fase 4. Solo Administrador con BACKUPS.MANAGE efectivo.</summary>
[Route("api/backups")]
public sealed class BackupsController(CurrentActorContextResolver actorContextResolver, IBackupService backups)
    : ApiControllerBase(actorContextResolver)
{
    public sealed record RecoveryCredentials([Required, MaxLength(256)] string Password);

    [HttpPost("restore/authorize")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    [ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
    public async Task<IActionResult> AuthorizeRecovery(RecoveryCredentials request,
        [FromServices] IAuthenticationService authentication, [FromServices] IMemoryCache cache,
        CancellationToken cancellationToken)
    {
        var actor = await GetActorAsync(cancellationToken);
        if (actor is null) return MissingActor();
        if (actor.HighestRoleLevel != RoleLevel.Administrador) return Forbid();
        var verified = await authentication.VerifyRestoreAdministratorAsync(actor.UserId, request.Password, cancellationToken);
        if (verified.IsFailure) return FromResult(verified);
        var overview = await backups.GetRestoreOverviewAsync(actor, cancellationToken);
        return FromResult(overview, value =>
        {
            var ticket = Guid.NewGuid();
            cache.Set(("restore", ticket), actor.UserId, TimeSpan.FromMinutes(5));
            return Ok(new { ticket, value.Copies });
        });
    }

    public sealed record ReviewRequest(Guid Ticket, Guid CopyId);
    public sealed record ApplyRequest(Guid Receipt, string Confirmation, bool Accepted);

    [HttpPost("restore/review")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    public async Task<IActionResult> Review(ReviewRequest request, [FromServices] IMemoryCache cache,
        [FromServices] IConfiguration config, [FromServices] IBackupRepository repository, CancellationToken ct)
    {
        var actor = await GetActorAsync(ct);
        if (actor is null) return MissingActor();
        if (actor.HighestRoleLevel != RoleLevel.Administrador) return Forbid();
        if (cache.Get<Guid>(("restore", request.Ticket)) != actor.UserId)
            return Problem(statusCode: 409, title: "Vuelve a confirmar tu contraseña.");
        if (string.IsNullOrEmpty(config.GetConnectionString("ControlPlusRecovery")))
            return Problem(statusCode: 409, title: "Falta preparar la recuperación en este equipo. Solicita al instalador que active los permisos.");
        var installation = await repository.GetActiveInstallationIdAsync(ct);
        var found = installation.HasValue ? await repository.GetCopyAsync(installation.Value, request.CopyId, ct) : null;
        if (found is not { } item || item.Copy.Estado != BackupCodes.CopyCompleted || !item.Copy.HashVerificado ||
            item.Execution.InstalacionId != installation || item.Execution.HashIntegridad is not { Length: 64 } hash ||
            item.Copy.UbicacionFinal is not { } path || !System.IO.File.Exists(path))
            return Problem(statusCode: 409, title: "La copia seleccionada ya no está disponible o verificada.");
        var source = new RecoverySource(request.CopyId, path, hash, item.Copy.Cifrado, item.Execution.InstalacionId);
        try
        {
            var summary = await RegisteredRecovery.PreviewAsync(config, source, ct);
            var job = new ConfirmedRecovery(Guid.NewGuid(), actor.UserId, source, summary);
            cache.Remove(("restore", request.Ticket));
            cache.Set(("review", job.Id), job, TimeSpan.FromMinutes(5));
            return Ok(new { receipt = job.Id, summary });
        }
        catch (BackupStepException ex) { return Problem(statusCode: 409, title: ex.Message); }
    }

    [HttpPost("restore/apply")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    public async Task<IActionResult> Apply(ApplyRequest request, [FromServices] IMemoryCache cache, CancellationToken ct)
    {
        var actor = await GetActorAsync(ct);
        if (actor is null) return MissingActor();
        if (actor.HighestRoleLevel != RoleLevel.Administrador) return Forbid();
        if (!request.Accepted || request.Confirmation != "RESTAURAR")
            return Problem(statusCode: 400, title: "Escribe RESTAURAR y acepta la confirmación.");
        if (cache.Get<ConfirmedRecovery>(("review", request.Receipt)) is not { } job || job.Actor != actor.UserId)
            return Problem(statusCode: 409, title: "La confirmación venció. Vuelve a revisar la copia.");
        lock (job)
        {
            if (!cache.TryGetValue(("review", job.Id), out _)) return Conflict();
            cache.Remove(("review", job.Id));
            if (!RecoveryWorker.Start(job))
                return Problem(statusCode: 409, title: "La recuperación requiere el servicio de ControlPlus instalado.");
        }
        return Accepted();
    }

    [HttpGet("restore/result/{receipt:guid}")]
    [Microsoft.AspNetCore.Authorization.AllowAnonymous]
    [ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
    public IActionResult RecoveryResult(Guid receipt) => Ok(new { state = RecoveryWorker.State(receipt) });

    /// <summary>Descarga la herramienta local de recuperación; no ejecuta cambios ni incluye datos o claves.</summary>
    [HttpGet("recovery-tool")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status403Forbidden)]
    [ProducesResponseType(StatusCodes.Status503ServiceUnavailable)]
    public async Task<IActionResult> GetRecoveryTool(CancellationToken cancellationToken)
    {
        var actor = await GetActorAsync(cancellationToken);
        if (actor is null) return MissingActor();
        if (actor.HighestRoleLevel != RoleLevel.Administrador) return Forbid();
        try
        {
            var bytes = RecoveryKitBuilder.Create(Path.Combine(AppContext.BaseDirectory, "recovery"));
            var version = ReleaseVersion.Display;
            return File(bytes, "application/zip", $"ControlPlus-Recuperacion-{version}.zip");
        }
        catch (IOException)
        {
            return Problem(statusCode: StatusCodes.Status503ServiceUnavailable,
                title: "La herramienta de recuperación no está completa. Usa Recuperar.cmd del paquete de instalación o solicita soporte.");
        }
        catch (UnauthorizedAccessException)
        {
            return Problem(statusCode: StatusCodes.Status503ServiceUnavailable,
                title: "No se pudo leer la herramienta de recuperación. Usa el paquete de instalación o solicita soporte.");
        }
    }

    /// <summary>Último respaldo, copias por destino, espacio libre y eventos recientes.</summary>
    [HttpGet("status")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    [ProducesResponseType<BackupStatusDto>(StatusCodes.Status200OK, "application/json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status401Unauthorized, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status403Forbidden, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status404NotFound, "application/problem+json")]
    public async Task<IActionResult> GetStatus(CancellationToken cancellationToken)
    {
        var actor = await GetActorAsync(cancellationToken);
        return actor is null ? MissingActor() : FromResult(await backups.GetStatusAsync(actor, cancellationToken), Ok);
    }

    /// <summary>Pide un respaldo manual; se ejecuta en segundo plano y su resultado aparece en el estado.</summary>
    [HttpPost("run")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    [ProducesResponseType<BackupRunRequested>(StatusCodes.Status202Accepted, "application/json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status401Unauthorized, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status403Forbidden, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status404NotFound, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status409Conflict, "application/problem+json")]
    public async Task<IActionResult> Run(CancellationToken cancellationToken)
    {
        var actor = await GetActorAsync(cancellationToken);
        return actor is null ? MissingActor()
            : FromResult(await backups.RequestManualAsync(actor, cancellationToken), value => Accepted(value));
    }

    /// <summary>Metas de RPO/RTO, última prueba de restauración y copias disponibles (maqueta 22c).</summary>
    [HttpGet("restore")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    [ProducesResponseType<RestoreOverviewDto>(StatusCodes.Status200OK, "application/json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status401Unauthorized, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status403Forbidden, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status404NotFound, "application/problem+json")]
    public async Task<IActionResult> GetRestore(CancellationToken cancellationToken)
    {
        var actor = await GetActorAsync(cancellationToken);
        return actor is null ? MissingActor() : FromResult(await backups.GetRestoreOverviewAsync(actor, cancellationToken), Ok);
    }

    /// <summary>Prueba restaurar la copia en una base temporal que se borra al terminar; nunca toca la base real.</summary>
    [HttpPost("copies/{copyId:guid}/restore-test")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    [ProducesResponseType<RestoreTestDto>(StatusCodes.Status200OK, "application/json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status401Unauthorized, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status403Forbidden, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status404NotFound, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status409Conflict, "application/problem+json")]
    public async Task<IActionResult> TestRestore(Guid copyId, CancellationToken cancellationToken)
    {
        var actor = await GetActorAsync(cancellationToken);
        return actor is null ? MissingActor() : FromResult(await backups.TestRestoreAsync(actor, copyId, cancellationToken), Ok);
    }

    /// <summary>Cambia las metas de respaldo y recuperación (pérdida máxima, tiempo para recuperar y días entre pruebas).</summary>
    [HttpPut("restore/goals")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    [Consumes("application/json")]
    [ProducesResponseType<RestoreOverviewDto>(StatusCodes.Status200OK, "application/json")]
    [ProducesResponseType<ValidationProblemDetails>(StatusCodes.Status400BadRequest, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status401Unauthorized, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status403Forbidden, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status409Conflict, "application/problem+json")]
    public async Task<IActionResult> UpdateRestoreGoals([FromBody] UpdateRestoreGoalsRequest request, CancellationToken cancellationToken)
    {
        var actor = await GetActorAsync(cancellationToken);
        return actor is null ? MissingActor()
            : FromResult(await backups.UpdateRestoreGoalsAsync(actor, request, cancellationToken), Ok);
    }

    /// <summary>Configura la carpeta de un destino (LOCAL_FISICO_SEPARADO o EXTERNO_CIFRADO) y si está activo.</summary>
    [HttpPut("destinations/{type}")]
    [PermissionAuthorize(PermissionCodes.BackupsManage)]
    [Consumes("application/json")]
    [ProducesResponseType<BackupDestinationDto>(StatusCodes.Status200OK, "application/json")]
    [ProducesResponseType<ValidationProblemDetails>(StatusCodes.Status400BadRequest, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status401Unauthorized, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status403Forbidden, "application/problem+json")]
    [ProducesResponseType<ProblemDetails>(StatusCodes.Status409Conflict, "application/problem+json")]
    public async Task<IActionResult> UpdateDestination(string type, [FromBody] UpdateBackupDestinationRequest request,
        CancellationToken cancellationToken)
    {
        var actor = await GetActorAsync(cancellationToken);
        return actor is null ? MissingActor()
            : FromResult(await backups.UpdateDestinationAsync(actor, type, request, cancellationToken), Ok);
    }
}
