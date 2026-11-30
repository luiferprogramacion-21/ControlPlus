using ControlPlus.Application.Backups;
using ControlPlus.Domain.Security;
using System.Data;
using ControlPlus.Application.Cash.Contracts;
using ControlPlus.Application.Cash.Ports;
using ControlPlus.Application.Common;
using ControlPlus.Application.Security.Contracts;
using ControlPlus.Application.Security.Ports;
using ControlPlus.Application.Security.Services;
using ControlPlus.Domain.OfficialModel;
using ControlPlus.Domain.Security.Enums;

namespace ControlPlus.Application.Cash.Services;

public sealed partial class CashService(
    ICashRepository repository,
    ICashTransactionManager transactionManager,
    IUnitOfWork unitOfWork,
    IPermissionChecker permissionChecker,
    IUserRepository userRepository,
    IPermissionRepository permissionRepository,
    IPasswordHasher passwordHasher,
    IAuthorizerCredentialResolver credentialResolver,
    ICredentialTokenGenerator tokenGenerator,
    IOperatorCredentialStore credentialStore,
    IAuditRepository auditRepository,
    IClock clock,
    ILoginAttemptCoordinator loginAttemptCoordinator,
    IBackupRequestQueue backupRequests) : ICashService
{
    private const int MaximumPageSize = 200;

    public async Task<Result<IReadOnlyCollection<CashClosureDifferenceReasonDto>>> ListClosureDifferenceReasonsAsync(
        ActorContext actor, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CashShiftManage, cancellationToken);
        if (error is not null) return Result.Failure<IReadOnlyCollection<CashClosureDifferenceReasonDto>>(error);

        var reasons = await repository.ListActiveDifferenceReasonsAsync(cancellationToken);
        return Result.Success<IReadOnlyCollection<CashClosureDifferenceReasonDto>>(
            reasons.Select(reason => new CashClosureDifferenceReasonDto(
                reason.Id, reason.Codigo, reason.Nombre, reason.Activo)).ToArray());
    }

    private static readonly (string Code, string Name)[] DefaultDifferenceReasons =
        ApprovedReasonCatalogs.CashClosureDifference;

    /// <summary>Creates the default reasons that are missing (never touches existing ones) and returns every reason.</summary>
    private async Task<IReadOnlyCollection<MotivoOperacion>> EnsureDefaultDifferenceReasonsAsync(
        Guid establishmentId, CancellationToken cancellationToken)
    {
        var existing = (await repository.GetDifferenceReasonsAsync(establishmentId, cancellationToken)).ToList();
        var created = new List<MotivoOperacion>();
        for (var index = 0; index < DefaultDifferenceReasons.Length; index++)
        {
            var (code, name) = DefaultDifferenceReasons[index];
            if (existing.Any(x => x.Codigo == code)) continue;
            created.Add(new MotivoOperacion
            {
                Id = Guid.CreateVersion7(), EstablecimientoId = establishmentId,
                TipoOperacion = CashConstants.CashDifferenceReasonType, Codigo = code, Nombre = name,
                Descripcion = name, OrdenVisual = (index + 1) * 10, Activo = true,
                FechaCreacion = clock.UtcNow.UtcDateTime, Version = 1
            });
        }
        if (created.Count > 0)
        {
            await repository.AddDifferenceReasonsAsync(created, cancellationToken);
            existing.AddRange(created);
        }
        return existing;
    }

    public async Task<Result<IReadOnlyCollection<CashClosureDifferenceReasonDto>>> InitializeClosureDifferenceReasonsAsync(
        ActorContext actor, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CashShiftManage, cancellationToken);
        if (error is not null) return Result.Failure<IReadOnlyCollection<CashClosureDifferenceReasonDto>>(error);
        await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
        var establishment = await repository.GetEstablishmentAsync(false, cancellationToken);
        if (establishment is null)
            return Result.Failure<IReadOnlyCollection<CashClosureDifferenceReasonDto>>(ApplicationError.NotFound("el establecimiento"));
        var reasons = await EnsureDefaultDifferenceReasonsAsync(establishment.Id, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return Result.Success<IReadOnlyCollection<CashClosureDifferenceReasonDto>>(
            reasons.Where(x => x.Activo).OrderBy(x => x.OrdenVisual).ThenBy(x => x.Codigo)
                .Select(x => new CashClosureDifferenceReasonDto(x.Id, x.Codigo, x.Nombre, x.Activo)).ToArray());
    }

    public async Task<Result<CashStateDto>> GetStateAsync(
        ActorContext actor, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CashOwnRead, cancellationToken);
        if (error is not null) return Result.Failure<CashStateDto>(error);

        var establishment = await repository.GetEstablishmentAsync(false, cancellationToken);
        if (establishment is null) return Result.Failure<CashStateDto>(ApplicationError.NotFound("el establecimiento activo"));
        var cash = await repository.GetCashRegisterAsync(false, cancellationToken);
        var shift = cash is null ? null : await repository.GetOpenShiftAsync(false, cancellationToken);
        var authorization = await userRepository.GetAuthorizationSnapshotAsync(actor.UserId, cancellationToken);
        var canManage = authorization is not null &&
            (authorization.PermissionCodes.Contains(PermissionCodes.CashShiftManage) ||
             authorization.PermissionCodes.Contains(PermissionCodes.CashMovementsManage) ||
             authorization.PermissionCodes.Contains(PermissionCodes.CashShiftModeManage));
        // En turno compartido todos, también quien administra la caja, venden con su sesión de operador:
        // RequiresOperatorSession indica que el turno la exige; OwnOperatorSession, si ya está activa.
        var shared = shift?.ModoOperacion == CashConstants.SharedMode;
        // Since 20 November 2026 any employee's card opens the terminal's session, so the active session is reported
        // whoever it belongs to, with the name of the person selling.
        var ownSession = shared
            ? (await repository.ListActiveOperatorSessionsAsync(shift!.Id, cancellationToken))
                .OrderByDescending(session => session.UsuarioId == actor.UserId).FirstOrDefault()
            : null;
        var operatorName = ownSession is null ? null : (await userRepository.GetByIdAsync(ownSession.UsuarioId, cancellationToken))?.DisplayName;
        // The seller's role decides whether a discount or wholesale price needs authorization, not the logged-in user's.
        var operatorSnapshot = ownSession is null ? null
            : await userRepository.GetAuthorizationSnapshotAsync(ownSession.UsuarioId, cancellationToken);
        var operatorRole = operatorSnapshot?.HighestRoleLevel switch
        {
            RoleLevel.Administrador => "ADMINISTRADOR", RoleLevel.Supervisor => "SUPERVISOR", RoleLevel.Cajero => "CAJERO", _ => null,
        };
        // Opción B del turno compartido (26/11/2026): con los permisos de quien pasó el carné, el menú apaga lo que no puede usar.
        IReadOnlyList<string>? operatorPermissions = operatorSnapshot?.PermissionCodes.Order(StringComparer.Ordinal).ToArray();
        var responsibleName = shift?.ModoOperacion == CashConstants.IndividualMode && shift.UsuarioResponsableId is Guid responsibleId
            ? (await userRepository.GetByIdAsync(responsibleId, cancellationToken))?.DisplayName
            : null;
        if (canManage || (shift?.ModoOperacion == CashConstants.IndividualMode && shift.UsuarioResponsableId == actor.UserId))
            return Result.Success(MapState(cash, shift, establishment) with
            {
                RequiresOperatorSession = shared,
                OwnOperatorSession = ownSession is null ? null : Map(ownSession),
                OpenShiftResponsibleName = responsibleName,
                ActiveOperatorName = operatorName,
                ActiveOperatorRole = operatorRole,
                LastInitialAmount = canManage && shift is null ? await repository.GetLastInitialAmountAsync(cancellationToken) : null,
                ActiveOperatorPermissions = operatorPermissions,
            });

        return Result.Success(new CashStateDto(null, null, null, null, false, null,
            cash is not null, shift is not null, shared,
            ownSession is null ? null : Map(ownSession), responsibleName, operatorName, operatorRole,
            ActiveOperatorPermissions: operatorPermissions));
    }

    public async Task<Result<CashRegisterDto>> ConfigureCashRegisterAsync(
        ActorContext actor,
        ConfigureCashRegisterRequest request,
        CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.ConfigurationManage, cancellationToken);
        if (error is not null) return Result.Failure<CashRegisterDto>(error);
        if (request is null || string.IsNullOrWhiteSpace(request.Code) || request.Code.Trim().Length > 50)
            return Result.Failure<CashRegisterDto>(Validation("El código de la caja es obligatorio y admite hasta 50 caracteres."));
        if (string.IsNullOrWhiteSpace(request.Name) || request.Name.Trim().Length > 100)
            return Result.Failure<CashRegisterDto>(Validation("El nombre de la caja es obligatorio y admite hasta 100 caracteres."));

        await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
        var installation = await repository.GetActiveInstallationForUpdateAsync(cancellationToken);
        if (installation is null) return Result.Failure<CashRegisterDto>(ApplicationError.NotFound("la instalación activa"));
        if (await repository.GetCashRegisterAsync(false, cancellationToken) is not null)
            return Result.Failure<CashRegisterDto>(ApplicationError.Conflict("La caja única de ControlPlus ya está configurada."));

        var cash = Caja.Create(installation.Id, request.Code, request.Name, clock.UtcNow);
        await repository.AddCashRegisterAsync(cash, cancellationToken);
        var correlationId = Guid.CreateVersion7();
        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.CashRegisterConfigured,
            nameof(Caja), cash.Id, new { cash.Codigo, cash.Nombre }, correlationId, null, null, null, null, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return Result.Success(Map(cash));
    }

    public async Task<Result<CashStateDto>> UpdateShiftModeAsync(
        ActorContext actor,
        UpdateCashShiftModeRequest request,
        CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CashShiftModeManage, cancellationToken);
        if (error is not null) return Result.Failure<CashStateDto>(error);
        var mode = NormalizeMode(request?.Mode);
        if (mode is null) return Result.Failure<CashStateDto>(Validation("El modo debe ser INDIVIDUAL o COMPARTIDO."));

        // Decisión D5 del 23/11/2026: el Administrador cambia el modo solo; el Supervisor, con la autorización del Administrador.
        var isAdministrator = (await userRepository.GetAuthorizationSnapshotAsync(actor.UserId, cancellationToken))
            ?.HighestRoleLevel == RoleLevel.Administrador;
        if (isAdministrator)
        {
            if (request!.Authorization is not null)
                return Result.Failure<CashStateDto>(Validation("El Administrador cambia el modo del turno sin autorización."));
            await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
            var result = await UpdateShiftModeWithinTransactionAsync(actor, request, mode, false, cancellationToken);
            if (result.IsSuccess) await transaction.CommitAsync(cancellationToken);
            return result;
        }

        if (request!.Authorization is null)
            return Result.Failure<CashStateDto>(ApplicationError.Forbidden(
                "Para cambiar el modo del turno, un Supervisor necesita la autorización del Administrador (carné o usuario y contraseña)."));
        if (request.Authorization.UsesCredential())
        {
            if (request.Authorization.MixesCredentialWithPassword())
                return Result.Failure<CashStateDto>(Validation("Envíe la credencial escaneada o usuario y contraseña, no ambos."));
            var (scannedUserName, scannedCredentialId) = await credentialResolver.ResolveOrUnknownAsync(request.Authorization.CredentialToken!, cancellationToken);
            request = request with { Authorization = request.Authorization with { UserName = scannedUserName, ResolvedCredentialId = scannedCredentialId } };
        }
        if (!request.Authorization!.IsComplete())
            return Result.Failure<CashStateDto>(Validation("Indique usuario y contraseña del Administrador o escanee su carné."));
        var account = request.Authorization.UserName!.Trim().ToUpperInvariant();
        return await loginAttemptCoordinator.ExecuteAsync(account,
            token => UpdateShiftModeWithinTransactionAsync(actor, request, mode, true, token), cancellationToken);
    }

    private async Task<Result<CashStateDto>> UpdateShiftModeWithinTransactionAsync(
        ActorContext actor, UpdateCashShiftModeRequest request, string mode, bool needsAuthorization, CancellationToken cancellationToken)
    {
        var establishment = await repository.GetEstablishmentAsync(true, cancellationToken);
        if (establishment is null) return Result.Failure<CashStateDto>(ApplicationError.NotFound("el establecimiento activo"));
        if (establishment.Version != request.Version)
            return Result.Failure<CashStateDto>(ApplicationError.ConcurrencyConflict("La configuración fue modificada por otra operación. Recargue la pantalla."));
        if (await repository.GetOpenShiftAsync(false, cancellationToken) is not null)
            return Result.Failure<CashStateDto>(ApplicationError.Conflict(
                "Hay un turno abierto. Ciérrelo primero en Caja; el nuevo modo aplica desde el próximo turno."));
        // 25/11/2026: la base no deja cambiar el modo con una sesión de operador activa ni con ventas sin terminar. Cerrar el turno
        // finaliza sus sesiones, así que una activa aquí es una anomalía. Sin turno
        // abierto, las ventas en espera de turnos cerrados ya no se pueden retomar: se descartan, como al guardar otra venta.
        if (await repository.HasActiveOperatorSessionAsync(cancellationToken))
            return Result.Failure<CashStateDto>(ApplicationError.Conflict(
                "No se puede cambiar el modo: quedó activa la sesión de un operador de un turno anterior. Pide ayuda al soporte técnico."));
        await repository.DiscardSaleDraftsOfClosedShiftsAsync(clock.UtcNow.UtcDateTime, cancellationToken);

        Usuario? authorizer = null;
        if (needsAuthorization)
        {
            var validated = await ValidateAuthorizerAsync(actor, request.Authorization, cancellationToken);
            if (validated.IsFailure || validated.Value!.HighestRoleLevel != RoleLevel.Administrador)
            {
                await AuditWriter.WriteCashFailureAsync(auditRepository, clock, actor.UserId,
                    AuditAction.CashShiftModeUpdated, nameof(Establecimiento), establishment.Id,
                    new { Failure = "INVALID_AUTHORIZER_CREDENTIALS_OR_PERMISSION", Mode = mode }, Guid.CreateVersion7(),
                    null, null, cancellationToken);
                await unitOfWork.SaveChangesAsync(cancellationToken);
                return Result.Failure<CashStateDto>(ApplicationError.Forbidden(
                    "Solo un Administrador activo autoriza el cambio del modo del turno. Revise el usuario y la contraseña o escanee su carné."));
            }
            authorizer = validated.Value;
        }

        establishment.ChangeCashShiftMode(mode, clock.UtcNow);
        var correlationId = Guid.CreateVersion7();
        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.CashShiftModeUpdated,
            nameof(Establecimiento), establishment.Id,
            new { Mode = mode, AuthorizedBy = authorizer?.UserName, AuthorizedWith = authorizer is null ? null : request.Authorization!.UsesCredential() ? "CARNE" : "CONTRASENA" },
            correlationId, authorizer?.Id, null, null, null, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        var cash = await repository.GetCashRegisterAsync(false, cancellationToken);
        return Result.Success(MapState(cash, null, establishment));
    }

    public async Task<Result<CashShiftDto>> OpenShiftAsync(
        ActorContext actor,
        OpenCashShiftRequest request,
        CancellationToken cancellationToken = default)
    {
        // A Supervisor or Administrador opens the cash alone; a Cajero needs the authorization of one of them.
        var canManage = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.CashShiftManage, cancellationToken);
        var error = await RequireAsync(actor, canManage ? PermissionCodes.CashShiftManage : PermissionCodes.CashOwnRead, cancellationToken);
        if (error is not null) return Result.Failure<CashShiftDto>(error);
        if (request is null || !IsWholeNonNegativeMoney(request.InitialAmount))
            return Result.Failure<CashShiftDto>(Validation("El monto inicial debe ser un valor entero de COP mayor o igual a cero."));
        if (request.Observations?.Length > 2000)
            return Result.Failure<CashShiftDto>(Validation("Las observaciones admiten hasta 2000 caracteres."));
        if (canManage && request.Authorization is not null)
            return Result.Failure<CashShiftDto>(Validation("Un Supervisor o Administrador abre la caja sin autorización."));
        if (!canManage)
        {
            if (request.Authorization is null)
                return Result.Failure<CashShiftDto>(ApplicationError.Forbidden("La apertura de caja necesita la autorización de un Supervisor o Administrador."));
            if (request.Authorization.UsesCredential())
            {
                if (request.Authorization.MixesCredentialWithPassword())
                    return Result.Failure<CashShiftDto>(Validation("Envíe la credencial escaneada o usuario y contraseña, no ambos."));
                var (scannedUserName, scannedCredentialId) = await credentialResolver.ResolveOrUnknownAsync(request.Authorization.CredentialToken!, cancellationToken);
                request = request with { Authorization = request.Authorization with { UserName = scannedUserName, ResolvedCredentialId = scannedCredentialId } };
            }
            if (!request.Authorization!.IsComplete())
                return Result.Failure<CashShiftDto>(Validation("Indique usuario y contraseña del autorizador o la credencial escaneada."));
            var account = request.Authorization.UserName!.Trim().ToUpperInvariant();
            return await loginAttemptCoordinator.ExecuteAsync(account,
                token => OpenWithinTransactionAsync(actor, request, true, token), cancellationToken);
        }

        await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
        var result = await OpenWithinTransactionAsync(actor, request, false, cancellationToken);
        if (result.IsSuccess) await transaction.CommitAsync(cancellationToken);
        return result;
    }

    private async Task<Result<CashShiftDto>> OpenWithinTransactionAsync(
        ActorContext actor, OpenCashShiftRequest request, bool needsAuthorization, CancellationToken cancellationToken)
    {
        Usuario? authorizer = null;
        if (needsAuthorization)
        {
            var validated = await ValidateAuthorizerAsync(actor, request.Authorization, cancellationToken);
            if (validated.IsFailure)
            {
                await AuditWriter.WriteCashFailureAsync(auditRepository, clock, actor.UserId,
                    AuditAction.CashOpenAuthorizationRejected, nameof(TurnoCaja), null,
                    new { Failure = "INVALID_AUTHORIZER_CREDENTIALS_OR_PERMISSION" }, Guid.CreateVersion7(),
                    null, null, cancellationToken);
                await unitOfWork.SaveChangesAsync(cancellationToken);
                return Result.Failure<CashShiftDto>(validated.Error!);
            }
            authorizer = validated.Value!;
        }
        var cash = await repository.GetCashRegisterAsync(true, cancellationToken);
        if (cash is null) return Result.Failure<CashShiftDto>(ApplicationError.Conflict("Debe configurar la caja antes de abrir el primer turno."));
        if (!cash.Activo) return Result.Failure<CashShiftDto>(ApplicationError.Conflict("La caja configurada está inactiva."));
        var existing = await repository.GetOpenShiftAsync(false, cancellationToken);
        if (existing is not null)
        {
            var today = await OperatingDateAsync(cancellationToken);
            var message = existing.FechaOperativa < today
                ? "Existe un turno abierto de un día anterior. Debe arquearlo y cerrarlo antes de continuar."
                : "Ya existe un turno abierto para la caja.";
            return Result.Failure<CashShiftDto>(ApplicationError.Conflict(message));
        }

        var establishment = await repository.GetEstablishmentAsync(false, cancellationToken);
        if (establishment is null) return Result.Failure<CashShiftDto>(ApplicationError.NotFound("el establecimiento activo"));
        var terminal = await repository.GetActiveTerminalAsync(cash.InstalacionId, cancellationToken);
        if (terminal is null) return Result.Failure<CashShiftDto>(ApplicationError.NotFound("la terminal activa"));
        var now = clock.UtcNow;
        // Quien abre elige la modalidad del turno; sin elección se usa la predeterminada del negocio.
        var mode = request.Mode is null ? establishment.ModoTurnoPredeterminado : NormalizeMode(request.Mode);
        if (mode is null) return Result.Failure<CashShiftDto>(Validation("La modalidad debe ser INDIVIDUAL o COMPARTIDO."));
        var shift = TurnoCaja.Open(cash.Id, terminal.Id, actor.UserId, mode,
            ToOperatingDate(now, establishment.ZonaHoraria), request.InitialAmount, request.Observations, now);
        await repository.AddShiftAsync(shift, cancellationToken);

        var correlationId = Guid.CreateVersion7();
        if (request.InitialAmount > 0)
        {
            await repository.AddMovementAsync(MovimientoCaja.Create(shift.Id, actor.UserId, null,
                CashConstants.OpeningMovement, CashConstants.OpeningMovement, request.InitialAmount,
                "Fondo inicial", correlationId, now), cancellationToken);
        }

        if (authorizer is not null)
        {
            var permission = await permissionRepository.GetByCodeAsync(PermissionCodes.CashShiftManage, cancellationToken);
            if (permission is null) return Result.Failure<CashShiftDto>(ApplicationError.Conflict("No existe el permiso estable CASH.SHIFT_MANAGE."));
            await repository.AddAuthorizationAsync(new AutorizacionOperacion
            {
                Id = Guid.CreateVersion7(), UsuarioSolicitanteId = actor.UserId, UsuarioAutorizadorId = authorizer.Id,
                PermisoId = permission.Id, TipoOperacion = "APERTURA_CAJA", CorrelacionId = correlationId,
                DescripcionOperacion = "Autorización de apertura de caja de un Cajero.",
                MetodoAutenticacion = request.Authorization.AuthenticationMethod(),
                CredencialAutorizadorId = request.Authorization?.ResolvedCredentialId,
                Resultado = "EXITOSA", Estado = "UTILIZADA", FechaSolicitud = now.UtcDateTime,
                FechaExpiracion = now.AddMinutes(5).UtcDateTime, FechaUtilizacion = now.UtcDateTime
            }, cancellationToken);
            authorizer.RegisterSuccessfulLogin(now);
            await userRepository.UpdateAsync(authorizer, cancellationToken);
        }

        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.CashShiftOpened,
            nameof(TurnoCaja), shift.Id, new { shift.ModoOperacion, shift.FechaOperativa, shift.MontoInicial },
            correlationId, null, null, terminal.Id, null, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return Result.Success(Map(shift));
    }

    public async Task<Result<PagedResult<CashMovementDto>>> ListMovementsAsync(
        ActorContext actor,
        CashMovementListQuery query,
        CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CashOwnRead, cancellationToken);
        if (error is not null) return Result.Failure<PagedResult<CashMovementDto>>(error);
        if (query.Page < 1 || query.PageSize is < 1 or > MaximumPageSize)
            return Result.Failure<PagedResult<CashMovementDto>>(Validation("La página debe ser positiva y pageSize debe estar entre 1 y 200."));
        var shift = await repository.GetOpenShiftAsync(false, cancellationToken);
        if (shift is null) return Result.Failure<PagedResult<CashMovementDto>>(ApplicationError.NotFound("un turno abierto"));
        var canSeeAll = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.CashShiftManage, cancellationToken)
            || await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.CashMovementsManage, cancellationToken);
        var result = await repository.ListMovementsAsync(shift.Id, canSeeAll ? null : actor.UserId, query.Page, query.PageSize, cancellationToken);
        return Result.Success(new PagedResult<CashMovementDto>(result.Items.Select(Map).ToArray(), result.Page, result.PageSize, result.TotalCount));
    }

    public Task<Result<CashMovementDto>> RegisterIncomeAsync(
        ActorContext actor, CreateCashMovementRequest request, CancellationToken cancellationToken = default) =>
        RegisterMovementAsync(actor, request, CashConstants.IncomeMovement, CashConstants.ManualIncomeCategory, AuditAction.CashMovementRegistered, cancellationToken);

    public Task<Result<CashMovementDto>> RegisterExpenseAsync(
        ActorContext actor, CreateCashMovementRequest request, CancellationToken cancellationToken = default) =>
        RegisterMovementAsync(actor, request, CashConstants.ExpenseMovement, CashConstants.ExpenseCategory, AuditAction.CashMovementRegistered, cancellationToken);

    public Task<Result<CashMovementDto>> RegisterCashDropAsync(
        ActorContext actor, CreateCashMovementRequest request, CancellationToken cancellationToken = default) =>
        RegisterMovementAsync(actor, request, CashConstants.ExpenseMovement, CashConstants.CashDropCategory, AuditAction.CashMovementRegistered, cancellationToken);

    public async Task<Result<CashReconciliationDto>> GetReconciliationAsync(
        ActorContext actor, CancellationToken cancellationToken = default)
    {
        // Auditoría del 23/11/2026 (C.1): el Cajero ve el arqueo solo de su propio turno individual, para poder cerrarlo.
        var canManage = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.CashShiftManage, cancellationToken);
        var error = await RequireAsync(actor, canManage ? PermissionCodes.CashShiftManage : PermissionCodes.CashOwnRead, cancellationToken);
        if (error is not null) return Result.Failure<CashReconciliationDto>(error);
        var shift = await repository.GetOpenShiftAsync(false, cancellationToken);
        if (shift is null) return Result.Failure<CashReconciliationDto>(ApplicationError.NotFound("un turno abierto"));
        if (!canManage && (shift.ModoOperacion != CashConstants.IndividualMode || shift.UsuarioResponsableId != actor.UserId))
            return Result.Failure<CashReconciliationDto>(ApplicationError.Forbidden("Solo quien abrió la caja, un Supervisor o el Administrador pueden contarla y cerrarla."));
        var expected = await repository.GetExpectedAmountsAsync(shift.Id, cancellationToken);
        var validation = ValidateExpectedMethods(expected);
        return validation is null
            ? Result.Success(MapReconciliation(shift, expected, null))
            : Result.Failure<CashReconciliationDto>(validation);
    }

    public async Task<Result<CashReconciliationDto>> CloseShiftAsync(
        ActorContext actor,
        Guid shiftId,
        CloseCashShiftRequest request,
        CancellationToken cancellationToken = default)
    {
        // Auditoría del 23/11/2026 (C.1): un Cajero cierra su propio turno individual con la autorización de un Supervisor o
        // del Administrador, igual que para abrirlo; quien administra la caja lo cierra solo, como antes.
        var canManage = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.CashShiftManage, cancellationToken);
        var error = await RequireAsync(actor, canManage ? PermissionCodes.CashShiftManage : PermissionCodes.CashOwnRead, cancellationToken);
        if (error is not null) return Result.Failure<CashReconciliationDto>(error);
        if (!canManage && request?.Authorization is null)
            return Result.Failure<CashReconciliationDto>(ApplicationError.Forbidden(
                "Para cerrar la caja, un Cajero necesita la autorización de un Supervisor o del Administrador (carné o usuario y contraseña)."));
        if (request?.PaymentMethods is null || request.PaymentMethods.Count == 0)
            return Result.Failure<CashReconciliationDto>(Validation("Debe registrar el valor contado o verificado para cada medio de pago."));
        if (request.PaymentMethods.Any(x => x is null || x.PaymentMethodId == Guid.Empty || !CashMoney.IsValid(x.CountedAmount)))
            return Result.Failure<CashReconciliationDto>(Validation("Cada valor contado debe ser un entero de COP dentro del rango monetario permitido."));
        if (request.PaymentMethods.Select(x => x.PaymentMethodId).Distinct().Count() != request.PaymentMethods.Count)
            return Result.Failure<CashReconciliationDto>(Validation("No se puede repetir un medio de pago en el arqueo."));
        if (request.DifferenceObservation?.Length > 2000)
            return Result.Failure<CashReconciliationDto>(Validation("La observación de diferencia admite hasta 2000 caracteres."));

        if (request?.Authorization is { } scanned && scanned.UsesCredential())
        {
            if (scanned.MixesCredentialWithPassword())
                return Result.Failure<CashReconciliationDto>(Validation("Envíe la credencial escaneada o usuario y contraseña, no ambos."));
            var (scannedUserName, scannedCredentialId) = await credentialResolver.ResolveOrUnknownAsync(scanned.CredentialToken!, cancellationToken);
            request = request with { Authorization = scanned with { UserName = scannedUserName, ResolvedCredentialId = scannedCredentialId } };
        }

        // The same account lock as login covers credentials and the complete financial
        // transaction. Failed credentials commit only their counter and failure audit;
        // successful credentials remain atomic with the closing, including COMMIT.
        Result<CashReconciliationDto> result;
        if (!string.IsNullOrWhiteSpace(request!.Authorization?.UserName))
            result = await loginAttemptCoordinator.ExecuteAsync(
                request.Authorization.UserName.Trim().ToUpperInvariant(),
                token => CloseWithinTransactionAsync(actor, shiftId, request, token), cancellationToken);
        else
        {
            await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
            result = await CloseWithinTransactionAsync(actor, shiftId, request, cancellationToken);
            await transaction.CommitAsync(cancellationToken);
        }
        // Fase 4: un respaldo después de cada cierre, ya confirmado; si el servicio está apagado el pedido se ignora.
        if (result.IsSuccess) backupRequests.Request(BackupCodes.CashClose);
        return result;
    }

    private async Task<Result<CashReconciliationDto>> CloseWithinTransactionAsync(
        ActorContext actor, Guid shiftId, CloseCashShiftRequest request, CancellationToken cancellationToken)
    {
        var canManage = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.CashShiftManage, cancellationToken);
        var permissionError = await RequireAsync(actor, canManage ? PermissionCodes.CashShiftManage : PermissionCodes.CashOwnRead, cancellationToken);
        if (permissionError is not null) return Result.Failure<CashReconciliationDto>(permissionError);
        var actorSnapshot = await userRepository.GetAuthorizationSnapshotAsync(actor.UserId, cancellationToken);
        var administratorSelfAuthorized = actorSnapshot?.HighestRoleLevel == RoleLevel.Administrador &&
            request.Authorization is null;
        var shift = await repository.GetShiftForUpdateAsync(shiftId, cancellationToken);
        if (shift is null) return Result.Failure<CashReconciliationDto>(ApplicationError.NotFound("el turno de caja"));
        if (!canManage && (shift.ModoOperacion != CashConstants.IndividualMode || shift.UsuarioResponsableId != actor.UserId))
            return Result.Failure<CashReconciliationDto>(ApplicationError.Forbidden(
                "Un Cajero solo puede cerrar la caja que él mismo abrió. Esta la cierra quien la abrió, un Supervisor o el Administrador."));
        var correlationId = Guid.CreateVersion7();
        Usuario? authorizer = null;
        if (request.Authorization is not null)
        {
            var credentials = await ValidateAuthorizerAsync(actor, request.Authorization, cancellationToken);
            if (credentials.IsFailure)
                return await RejectCloseAuthorizationAsync(actor, shift, correlationId, credentials.Error!, cancellationToken);
            authorizer = credentials.Value!;
        }
        if (!shift.IsOpen) return Result.Failure<CashReconciliationDto>(ApplicationError.Conflict("El turno ya está cerrado."));
        if (shift.Version != request.Version)
            return Result.Failure<CashReconciliationDto>(ApplicationError.ConcurrencyConflict("El turno cambió después del arqueo. Actualice los valores esperados."));

        var expected = await repository.GetExpectedAmountsAsync(shift.Id, cancellationToken);
        var expectedValidation = ValidateExpectedMethods(expected);
        if (expectedValidation is not null) return Result.Failure<CashReconciliationDto>(expectedValidation);
        var counted = request.PaymentMethods.ToDictionary(x => x.PaymentMethodId, x => x.CountedAmount);
        // Only the physical cash is counted. Nequi, transfers and any other medium cannot be verified by hand, so the system
        // total is taken as counted (difference 0) and shown as information.
        if (!expected.Where(x => x.AffectsCash).Select(x => x.PaymentMethodId).ToHashSet().SetEquals(counted.Keys))
            return Result.Failure<CashReconciliationDto>(Validation("El arqueo solo incluye el efectivo contado físicamente; los demás medios de pago se toman del sistema."));
        if (expected.Any(x => x.AffectsCash && counted[x.PaymentMethodId] < 0))
            return Result.Failure<CashReconciliationDto>(Validation("El efectivo físico contado no puede ser negativo."));
        counted = expected.ToDictionary(x => x.PaymentMethodId, x => x.AffectsCash ? counted[x.PaymentMethodId] : x.ExpectedAmount);

        var details = expected.Select(item => new DetalleArqueoMedioPago
        {
            Id = Guid.CreateVersion7(),
            TurnoCajaId = shift.Id,
            MetodoPagoId = item.PaymentMethodId,
            ValorEsperado = item.ExpectedAmount,
            ValorContado = counted[item.PaymentMethodId],
            Diferencia = CashMoney.Subtract(counted[item.PaymentMethodId], item.ExpectedAmount)
        }).ToArray();
        var totalExpected = CashMoney.Sum(details.Select(x => x.ValorEsperado));
        var totalCounted = CashMoney.Sum(details.Select(x => x.ValorContado));
        var totalDifference = CashMoney.Subtract(totalCounted, totalExpected);
        CashMoney.Sum(details.Select(x => x.Diferencia));
        var cashExpected = CashMoney.Sum(details.Where(x => expected.Single(e => e.PaymentMethodId == x.MetodoPagoId).AffectsCash).Select(x => x.ValorEsperado));
        var cashCounted = CashMoney.Sum(details.Where(x => expected.Single(e => e.PaymentMethodId == x.MetodoPagoId).AffectsCash).Select(x => x.ValorContado));
        var now = clock.UtcNow;
        MotivoOperacion? reason = null;
        AutorizacionOperacion? authorization = null;

        if (totalDifference == 0)
        {
            if (request.DifferenceReasonId is not null || (canManage && request.Authorization is not null))
                return Result.Failure<CashReconciliationDto>(Validation("Un cierre sin diferencia no requiere motivo ni autorización."));
        }
        else
        {
            if (request.DifferenceReasonId is Guid reasonId)
            {
                reason = await repository.GetActiveDifferenceReasonAsync(reasonId, cancellationToken);
                if (reason is null) return Result.Failure<CashReconciliationDto>(ApplicationError.NotFound("el motivo activo de diferencia de caja"));
            }
            else if (administratorSelfAuthorized || !canManage)
            {
                // El Cajero no consulta el catálogo de motivos: escribe qué pasó y se registra el motivo genérico (23/11/2026).
                if (!canManage && string.IsNullOrWhiteSpace(request.DifferenceObservation))
                    return Result.Failure<CashReconciliationDto>(Validation("Escribe qué pasó con la diferencia de la caja."));
                // The Administrator may close without choosing a reason: the generic "OTRO" is recorded.
                var establishment = await repository.GetEstablishmentAsync(false, cancellationToken);
                if (establishment is null) return Result.Failure<CashReconciliationDto>(ApplicationError.NotFound("el establecimiento"));
                var all = await EnsureDefaultDifferenceReasonsAsync(establishment.Id, cancellationToken);
                reason = all.FirstOrDefault(x => x.Codigo == "OTRO" && x.Activo) ?? all.FirstOrDefault(x => x.Activo);
                if (reason is null) return Result.Failure<CashReconciliationDto>(ApplicationError.NotFound("el motivo activo de diferencia de caja"));
            }
            else return Result.Failure<CashReconciliationDto>(Validation("Debe seleccionar un motivo para la diferencia."));
            if (administratorSelfAuthorized)
            {
                authorizer = await repository.GetUserForUpdateAsync(actor.UserId, cancellationToken);
                if (authorizer is null || !authorizer.IsActive)
                    return Result.Failure<CashReconciliationDto>(ApplicationError.Forbidden());
            }
            if (authorizer is null)
                return await RejectCloseAuthorizationAsync(actor, shift, correlationId,
                    ApplicationError.Forbidden("El cierre con diferencia requiere credenciales de autorización."), cancellationToken);
            var permission = await permissionRepository.GetByCodeAsync(PermissionCodes.CashShiftManage, cancellationToken);
            if (permission is null) return Result.Failure<CashReconciliationDto>(ApplicationError.Conflict("No existe el permiso estable CASH.SHIFT_MANAGE."));
            authorization = new AutorizacionOperacion
            {
                Id = Guid.CreateVersion7(),
                UsuarioSolicitanteId = actor.UserId,
                UsuarioAutorizadorId = authorizer.Id,
                PermisoId = permission.Id,
                TipoOperacion = CashConstants.CashDifferenceAuthorizationType,
                CorrelacionId = correlationId,
                DescripcionOperacion = administratorSelfAuthorized
                    ? "Autorización de cierre de caja con diferencia por Administrador sin segundo autorizador."
                    : "Autorización de cierre de caja con diferencia.",
                Motivo = reason.Codigo,
                MetodoAutenticacion = request.Authorization.AuthenticationMethod(),
                CredencialAutorizadorId = request.Authorization?.ResolvedCredentialId,
                Resultado = "EXITOSA",
                Estado = "AUTORIZADA",
                FechaSolicitud = now.UtcDateTime,
                FechaExpiracion = now.AddMinutes(5).UtcDateTime
            };
            await repository.AddAuthorizationAsync(authorization, cancellationToken);
        }

        // Details must be inserted while the shift is still open. These saves are
        // deliberately inside one transaction: deferred validation happens at COMMIT.
        await repository.AddReconciliationDetailsAsync(details, cancellationToken);
        if (authorizer is not null && !administratorSelfAuthorized)
        {
            authorizer.RegisterSuccessfulLogin(now);
            await userRepository.UpdateAsync(authorizer, cancellationToken);
        }
        await unitOfWork.SaveChangesAsync(cancellationToken);
        if (authorization is not null)
        {
            var cash = await repository.GetCashRegisterAsync(false, cancellationToken);
            var establishment = await repository.GetEstablishmentAsync(false, cancellationToken);
            var link = new AutorizacionCierreTurno
            {
                TurnoCajaId = shift.Id, AutorizacionId = authorization.Id, CorrelacionId = correlationId,
                UsuarioEjecutorId = actor.UserId, FechaVinculacion = now.UtcDateTime,
                InstalacionId = cash!.InstalacionId, EstablecimientoId = establishment!.Id
            };
            await repository.AddCloseAuthorizationLinkAsync(link, cancellationToken);
            await unitOfWork.SaveChangesAsync(cancellationToken);
        }
        var sessions = await repository.ListActiveOperatorSessionsAsync(shift.Id, cancellationToken);
        foreach (var session in sessions)
        {
            session.Close(now, "CIERRE_TURNO");
            await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.OperatorSessionClosed,
                nameof(SesionOperador), session.Id,
                new { session.UsuarioId, session.TurnoCajaId, session.Estado, session.MotivoCierre, Automatic = true },
                correlationId, authorizer?.Id, session.Id, session.TerminalId, "CIERRE_TURNO", cancellationToken);
        }
        shift.Close(actor.UserId, cashExpected, cashCounted, totalDifference, reason?.Id,
            authorization?.Id, request.DifferenceObservation, now);
        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.CashReconciled,
            nameof(DetalleArqueoMedioPago), shift.Id,
            new { TotalExpected = totalExpected, TotalCounted = totalCounted, CashDifference = shift.Diferencia, TotalDifference = totalDifference,
                AuthorizationMode = administratorSelfAuthorized && totalDifference != 0 ? "ADMINISTRATOR_SELF" :
                    authorization is not null ? "OTHER_USER" : authorizer is not null ? "CASHIER_CLOSE_AUTHORIZED" : "NONE",
                PaymentMethods = details.Select(x => new { x.MetodoPagoId, x.ValorEsperado, x.ValorContado, x.Diferencia }) },
            correlationId, authorizer?.Id, null, shift.TerminalId, reason?.Codigo, cancellationToken);
        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.CashShiftClosed,
            nameof(TurnoCaja), shift.Id, new { shift.FechaOperativa, CashDifference = shift.Diferencia,
                TotalDifference = totalDifference,
                AuthorizationMode = administratorSelfAuthorized && totalDifference != 0 ? "ADMINISTRATOR_SELF" :
                    authorization is not null ? "OTHER_USER" : authorizer is not null ? "CASHIER_CLOSE_AUTHORIZED" : "NONE" },
            correlationId, authorizer?.Id, null, shift.TerminalId, reason?.Codigo, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return Result.Success(MapReconciliation(shift, expected, counted));
    }

    private async Task<Result<CashReconciliationDto>> RejectCloseAuthorizationAsync(
        ActorContext actor, TurnoCaja shift, Guid correlationId, ApplicationError error, CancellationToken cancellationToken)
    {
        await AuditWriter.WriteCashFailureAsync(auditRepository, clock, actor.UserId,
            AuditAction.CashCloseAuthorizationRejected, nameof(TurnoCaja), shift.Id,
            new { Failure = "INVALID_AUTHORIZER_CREDENTIALS_OR_PERMISSION" }, correlationId,
            shift.TerminalId, null, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return Result.Failure<CashReconciliationDto>(error);
    }

    public async Task<Result<IssuedOperatorCredentialDto>> IssueOperatorCredentialAsync(
        ActorContext actor,
        Guid userId,
        IssueOperatorCredentialRequest request,
        CancellationToken cancellationToken = default)
    {
        var error = await RequireCredentialAdministratorAsync(actor, cancellationToken);
        if (error is not null) return Result.Failure<IssuedOperatorCredentialDto>(error);
        var expiresAtUtc = request?.ExpiresAtUtc;
        if (expiresAtUtc is DateTimeOffset expires && (expires.Offset != TimeSpan.Zero || expires <= clock.UtcNow))
            return Result.Failure<IssuedOperatorCredentialDto>(Validation("La fecha de vencimiento debe ser UTC y posterior al momento actual."));

        await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
        var user = await repository.GetUserForUpdateAsync(userId, cancellationToken);
        if (user is null) return Result.Failure<IssuedOperatorCredentialDto>(ApplicationError.NotFound("el usuario"));
        if (!user.IsActive) return Result.Failure<IssuedOperatorCredentialDto>(ApplicationError.Conflict("Solo un usuario activo y no bloqueado puede recibir credencial."));
        var now = clock.UtcNow;
        var existing = await repository.GetActiveCredentialForUserAsync(userId, cancellationToken: cancellationToken);
        existing?.Revoke(actor.UserId, now, "REEMPLAZO");

        var token = tokenGenerator.Generate();
        var fragment = token[^Math.Min(8, token.Length)..];
        var credential = new CredencialUsuario
        {
            Id = Guid.CreateVersion7(), UsuarioId = user.Id, TokenHash = passwordHasher.Hash(token),
            FragmentoVisible = fragment, FormatoCodigo = "CODE128", Estado = "ACTIVA", EmitidaPorId = actor.UserId,
            FechaEmision = now.UtcDateTime, FechaVencimiento = expiresAtUtc?.UtcDateTime, Version = 1
        };
        await repository.AddCredentialAsync(credential, cancellationToken);
        if (existing is not null) await credentialStore.RemoveAsync(userId, existing.Id, cancellationToken);
        await credentialStore.StoreAsync(userId, credential.Id, token, cancellationToken);
        var correlationId = Guid.CreateVersion7();
        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.OperatorCredentialIssued,
            nameof(CredencialUsuario), credential.Id, new { credential.UsuarioId, credential.FormatoCodigo, credential.FragmentoVisible, credential.FechaVencimiento },
            correlationId, null, null, null, null, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return Result.Success(new IssuedOperatorCredentialDto(credential.Id, credential.UsuarioId, credential.FormatoCodigo,
            token, credential.FragmentoVisible, Utc(credential.FechaEmision), OptionalUtc(credential.FechaVencimiento)));
    }

    public async Task<Result<OperatorSessionDto>> StartOperatorSessionAsync(
        ActorContext actor,
        StartOperatorSessionRequest request,
        CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CashOwnRead, cancellationToken);
        if (error is not null) return Result.Failure<OperatorSessionDto>(error);
        // Pruebas del usuario del 25/11/2026: quien opera también puede escribir su usuario y contraseña en lugar del carné.
        if (!string.IsNullOrWhiteSpace(request?.UserName) || !string.IsNullOrEmpty(request?.Password))
        {
            if (!string.IsNullOrWhiteSpace(request!.CredentialToken))
                return Result.Failure<OperatorSessionDto>(Validation("Pase el carné o escriba usuario y contraseña, no ambos."));
            if (string.IsNullOrWhiteSpace(request.UserName) || string.IsNullOrEmpty(request.Password))
                return Result.Failure<OperatorSessionDto>(Validation("Escriba el usuario y la contraseña de quien hace la operación."));
            var userName = request.UserName.Trim();
            return await loginAttemptCoordinator.ExecuteAsync(userName.ToUpperInvariant(),
                token => StartPasswordOperatorSessionAsync(actor, userName, request.Password, token), cancellationToken);
        }
        if (request is null || string.IsNullOrWhiteSpace(request.CredentialToken))
            return Result.Failure<OperatorSessionDto>(Validation("La credencial Code 128 es obligatoria."));

        await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
        var shift = await repository.GetOpenShiftAsync(true, cancellationToken);
        if (shift is null) return Result.Failure<OperatorSessionDto>(ApplicationError.NotFound("un turno abierto"));
        if (shift.ModoOperacion != CashConstants.SharedMode)
            return Result.Failure<OperatorSessionDto>(ApplicationError.Conflict("Las sesiones rápidas solo están disponibles en turnos compartidos."));
        // Decision of 20 November 2026: in a shared shift ANY employee's card opens the session, whoever is logged in on the
        // terminal; the session (and the sale it unlocks) belongs to the card's owner. The scanned token identifies the
        // credential by its visible last digits and its slow hash.
        var now = clock.UtcNow;
        var token = request.CredentialToken.Trim();
        var fragment = token[^Math.Min(8, token.Length)..];
        Guid? ownerId = null;
        foreach (var candidate in await repository.ListActiveCredentialsAsync(cancellationToken))
        {
            if (candidate.FragmentoVisible != fragment || candidate.FormatoCodigo != "CODE128" ||
                (candidate.FechaVencimiento is not null && candidate.FechaVencimiento <= now.UtcDateTime) ||
                !passwordHasher.Verify(token, candidate.TokenHash)) continue;
            ownerId = candidate.UsuarioId;
            break;
        }
        // A Serializable transaction may have waited on the shift using an older snapshot.
        // Lock the credential too: a revocation committed during that wait must abort the stale
        // start with a concurrency conflict, rather than create a session from its old ACTIVA row.
        var credential = ownerId is Guid owner
            ? await repository.GetActiveCredentialForUserAsync(owner, forUpdate: true, cancellationToken)
            : null;
        if (credential is null || credential.FormatoCodigo != "CODE128" ||
            (credential.FechaVencimiento is not null && credential.FechaVencimiento <= now.UtcDateTime) ||
            !passwordHasher.Verify(token, credential.TokenHash))
            return Result.Failure<OperatorSessionDto>(ApplicationError.Unauthorized("El carné no es válido, fue reemplazado o venció."));
        // The owner must be an active, unlocked user (the snapshot excludes inactive and locked accounts).
        if (await userRepository.GetAuthorizationSnapshotAsync(credential.UsuarioId, cancellationToken) is null)
            return Result.Failure<OperatorSessionDto>(ApplicationError.Unauthorized("El dueño de este carné está inactivo o bloqueado."));
        var started = await OpenOperatorSessionAsync(actor, shift, credential, "CARNE", now, cancellationToken);
        if (started.IsSuccess) await transaction.CommitAsync(cancellationToken);
        return started;
    }

    /// <summary>
    /// Sesión de operador con usuario y contraseña (25/11/2026). Corre dentro del coordinador de intentos de inicio de sesión:
    /// una contraseña errada guarda su intento fallido (5 bloquean al usuario), como al ingresar al sistema.
    /// </summary>
    private async Task<Result<OperatorSessionDto>> StartPasswordOperatorSessionAsync(
        ActorContext actor, string userName, string password, CancellationToken cancellationToken)
    {
        var shift = await repository.GetOpenShiftAsync(true, cancellationToken);
        if (shift is null) return Result.Failure<OperatorSessionDto>(ApplicationError.NotFound("un turno abierto"));
        if (shift.ModoOperacion != CashConstants.SharedMode)
            return Result.Failure<OperatorSessionDto>(ApplicationError.Conflict("Las sesiones rápidas solo están disponibles en turnos compartidos."));
        var invalid = ApplicationError.Unauthorized("Usuario o contraseña incorrectos.");
        var user = await userRepository.GetByUserNameAsync(userName, cancellationToken);
        if (user is null) return Result.Failure<OperatorSessionDto>(invalid);
        user = await repository.GetUserForUpdateAsync(user.Id, cancellationToken) ?? user;
        var now = clock.UtcNow;
        if (!passwordHasher.Verify(password, user.PasswordHash))
        {
            var wasLocked = user.RegisterFailedLogin(now);
            await userRepository.UpdateAsync(user, cancellationToken);
            if (wasLocked)
                await AuditWriter.WriteAsync(auditRepository, clock, user.Id, AuditAction.UserLocked, nameof(Usuario), user.Id,
                    new { user.UserName, FailedLoginAttempts = user.FailedLoginAttempts }, cancellationToken);
            await unitOfWork.SaveChangesAsync(cancellationToken);
            return Result.Failure<OperatorSessionDto>(invalid);
        }
        if (!user.IsActive || await userRepository.GetAuthorizationSnapshotAsync(user.Id, cancellationToken) is null)
            return Result.Failure<OperatorSessionDto>(ApplicationError.Unauthorized("Ese usuario está inactivo o bloqueado."));
        var credential = await repository.GetActiveCredentialForUserAsync(user.Id, forUpdate: true, cancellationToken);
        if (credential is null || credential.FormatoCodigo != "CODE128" ||
            (credential.FechaVencimiento is not null && credential.FechaVencimiento <= now.UtcDateTime))
            // 25/11/2026: código propio para que la ventana explique los pasos y quién los hace.
            return Result.Failure<OperatorSessionDto>(new ApplicationError(OperatorCardMissingCode,
                "Ese usuario no tiene un carné vigente. Lo emite el Administrador en Administración → Usuarios → Abrir ficha → pestaña Carné → Emitir carné."));
        user.RegisterSuccessfulLogin(now);
        await userRepository.UpdateAsync(user, cancellationToken);
        return await OpenOperatorSessionAsync(actor, shift, credential, "CONTRASENA", now, cancellationToken);
    }

    /// <summary>Quien escribió su usuario y contraseña no tiene carné vigente (409).</summary>
    public const string OperatorCardMissingCode = "operator.card_missing";

    private async Task<Result<OperatorSessionDto>> OpenOperatorSessionAsync(ActorContext actor, TurnoCaja shift,
        CredencialUsuario credential, string method, DateTimeOffset now, CancellationToken cancellationToken)
    {
        if (await repository.GetActiveOperatorSessionForUpdateAsync(shift.TerminalId, cancellationToken) is not null)
            return Result.Failure<OperatorSessionDto>(ApplicationError.Conflict("La terminal ya tiene una sesión de operador activa."));

        var correlationId = Guid.CreateVersion7();
        var session = new SesionOperador
        {
            Id = Guid.CreateVersion7(), TurnoCajaId = shift.Id, TerminalId = shift.TerminalId,
            UsuarioId = credential.UsuarioId, CredencialUsuarioId = credential.Id,
            FechaInicio = now.UtcDateTime, FechaUltimoUso = now.UtcDateTime,
            Estado = CashConstants.ActiveSessionState, CorrelacionId = correlationId
        };
        await repository.AddOperatorSessionAsync(session, cancellationToken);
        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.OperatorSessionStarted,
            nameof(SesionOperador), session.Id, new { session.TurnoCajaId, session.TerminalId, credential.FragmentoVisible, OperatorUserId = session.UsuarioId, IdentifiedWith = method },
            correlationId, null, session.Id, session.TerminalId, null, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return Result.Success(Map(session));
    }

    public async Task<Result<OperatorSessionDto>> CloseOperatorSessionAsync(
        ActorContext actor, Guid sessionId, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CashOwnRead, cancellationToken);
        if (error is not null) return Result.Failure<OperatorSessionDto>(error);
        await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
        var session = await repository.GetOperatorSessionForUpdateAsync(sessionId, cancellationToken);
        if (session is null) return Result.Failure<OperatorSessionDto>(ApplicationError.NotFound("la sesión de operador"));
        var canManage = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.CashShiftManage, cancellationToken);
        if (session.UsuarioId != actor.UserId && !canManage)
            return Result.Failure<OperatorSessionDto>(ApplicationError.Forbidden());
        if (!session.IsActive) return Result.Failure<OperatorSessionDto>(ApplicationError.Conflict("La sesión de operador ya finalizó."));
        session.Close(clock.UtcNow, "MANUAL");
        var correlationId = Guid.CreateVersion7();
        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, AuditAction.OperatorSessionClosed,
            nameof(SesionOperador), session.Id, new { session.Estado, session.MotivoCierre }, correlationId,
            null, session.Id, session.TerminalId, null, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return Result.Success(Map(session));
    }

    private async Task<Result<CashMovementDto>> RegisterMovementAsync(
        ActorContext actor,
        CreateCashMovementRequest request,
        string type,
        string category,
        AuditAction action,
        CancellationToken cancellationToken)
    {
        var error = await RequireAsync(actor, PermissionCodes.CashMovementsManage, cancellationToken);
        if (error is not null) return Result.Failure<CashMovementDto>(error);
        if (request is null || !IsWholePositiveMoney(request.Amount))
            return Result.Failure<CashMovementDto>(Validation("El monto debe ser un valor entero de COP mayor que cero."));
        if (string.IsNullOrWhiteSpace(request.Concept) || request.Concept.Trim().Length > 500)
            return Result.Failure<CashMovementDto>(Validation("El concepto es obligatorio y admite hasta 500 caracteres."));

        // Pruebas del usuario del 24/11/2026 (punto 13): todo movimiento manual (ingreso, gasto o retiro) pide autorizador.
        // El Administrador lo registra solo. 25/11/2026: el Supervisor y también el Cajero con permiso necesitan al
        // Administrador; un Supervisor no autoriza movimientos de caja.
        var actorLevel = (await userRepository.GetAuthorizationSnapshotAsync(actor.UserId, cancellationToken))?.HighestRoleLevel;
        if (actorLevel == RoleLevel.Administrador)
        {
            if (request.Authorization is not null)
                return Result.Failure<CashMovementDto>(Validation("El Administrador registra movimientos de caja sin autorización."));
            await using var transaction = await transactionManager.BeginAsync(IsolationLevel.Serializable, cancellationToken);
            var result = await RegisterMovementWithinTransactionAsync(actor, request, type, category, action, false, cancellationToken);
            if (result.IsSuccess) await transaction.CommitAsync(cancellationToken);
            return result;
        }

        if (request.Authorization is null)
            return Result.Failure<CashMovementDto>(ApplicationError.Forbidden(
                "Para registrar un movimiento de caja se necesita la autorización del Administrador (carné o usuario y contraseña)."));
        if (request.Authorization.UsesCredential())
        {
            if (request.Authorization.MixesCredentialWithPassword())
                return Result.Failure<CashMovementDto>(Validation("Envíe la credencial escaneada o usuario y contraseña, no ambos."));
            var (scannedUserName, scannedCredentialId) = await credentialResolver.ResolveOrUnknownAsync(request.Authorization.CredentialToken!, cancellationToken);
            request = request with { Authorization = request.Authorization with { UserName = scannedUserName, ResolvedCredentialId = scannedCredentialId } };
        }
        if (!request.Authorization!.IsComplete())
            return Result.Failure<CashMovementDto>(Validation("Indique usuario y contraseña de quien autoriza o escanee su carné."));
        // El mismo bloqueo por cuenta que el inicio de sesión: una contraseña errada guarda solo su intento fallido y la auditoría.
        var account = request.Authorization.UserName!.Trim().ToUpperInvariant();
        return await loginAttemptCoordinator.ExecuteAsync(account,
            token => RegisterMovementWithinTransactionAsync(actor, request, type, category, action, true, token), cancellationToken);
    }

    private async Task<Result<CashMovementDto>> RegisterMovementWithinTransactionAsync(
        ActorContext actor,
        CreateCashMovementRequest request,
        string type,
        string category,
        AuditAction action,
        bool needsAuthorization,
        CancellationToken cancellationToken)
    {
        var shift = await repository.GetOpenShiftAsync(true, cancellationToken);
        if (shift is null) return Result.Failure<CashMovementDto>(ApplicationError.NotFound("un turno abierto"));
        if (!shift.IsOpen) return Result.Failure<CashMovementDto>(ApplicationError.Conflict("No se pueden registrar movimientos en un turno cerrado."));
        Usuario? authorizer = null;
        if (needsAuthorization)
        {
            var validated = await ValidateAuthorizerAsync(actor, request.Authorization, cancellationToken, administratorOnly: true);
            if (validated.IsFailure)
            {
                await AuditWriter.WriteCashFailureAsync(auditRepository, clock, actor.UserId,
                    AuditAction.CashMovementAuthorizationRejected, nameof(MovimientoCaja), null,
                    new { Failure = "INVALID_AUTHORIZER_CREDENTIALS_OR_PERMISSION", Category = category, request.Amount },
                    Guid.CreateVersion7(), shift.TerminalId, null, cancellationToken);
                await unitOfWork.SaveChangesAsync(cancellationToken);
                return Result.Failure<CashMovementDto>(validated.Error!);
            }
            authorizer = validated.Value!;
        }
        SesionOperador? session = null;
        if (shift.ModoOperacion == CashConstants.IndividualMode)
        {
            if (request.OperatorSessionId is not null)
                return Result.Failure<CashMovementDto>(Validation("Un turno individual no utiliza sesión rápida de operador."));
            if (shift.UsuarioResponsableId != actor.UserId)
                return Result.Failure<CashMovementDto>(ApplicationError.Forbidden("Solo el responsable puede operar un turno individual."));
        }
        else
        {
            if (request.OperatorSessionId is not Guid sessionId)
                return Result.Failure<CashMovementDto>(SharedShift.CardRequired());
            session = await repository.GetOperatorSessionForUpdateAsync(sessionId, cancellationToken);
            if (session is not null && session.UsuarioId != actor.UserId)
                return Result.Failure<CashMovementDto>(ApplicationError.Forbidden("La sesión de operador no pertenece al usuario autenticado."));
            if (session is null || !session.IsActive || session.TurnoCajaId != shift.Id || session.TerminalId != shift.TerminalId || session.UsuarioId != actor.UserId)
                return Result.Failure<CashMovementDto>(SharedShift.CardRequired());
            session.FechaUltimoUso = clock.UtcNow.UtcDateTime;
        }

        var expectedAmounts = await repository.GetExpectedAmountsAsync(shift.Id, cancellationToken);
        var expectedValidation = ValidateExpectedMethods(expectedAmounts);
        if (expectedValidation is not null) return Result.Failure<CashMovementDto>(expectedValidation);
        var availableCash = CashMoney.Sum(expectedAmounts.Where(x => x.AffectsCash).Select(x => x.ExpectedAmount));
        if (type == CashConstants.ExpenseMovement)
        {
            if (request.Amount > availableCash)
                return Result.Failure<CashMovementDto>(ApplicationError.Conflict(
                    $"No puedes sacar ${request.Amount.ToString("N0", System.Globalization.CultureInfo.GetCultureInfo("es-CO"))} de la caja: solo tiene ${Math.Max(0, availableCash).ToString("N0", System.Globalization.CultureInfo.GetCultureInfo("es-CO"))} en efectivo. Revisa el monto."));
        }
        var signedAmount = type == CashConstants.ExpenseMovement ? -request.Amount : request.Amount;
        CashMoney.Require(CashMoney.Add(availableCash, signedAmount), allowNegative: false);
        CashMoney.Add(CashMoney.Sum(expectedAmounts.Select(x => x.ExpectedAmount)), signedAmount);

        var correlationId = Guid.CreateVersion7();
        var movement = MovimientoCaja.Create(shift.Id, actor.UserId, session?.Id, type, category,
            request.Amount, request.Concept, correlationId, clock.UtcNow);
        await repository.AddMovementAsync(movement, cancellationToken);
        repository.MarkShiftChanged(shift);
        if (authorizer is not null)
        {
            var now = clock.UtcNow;
            var permission = await permissionRepository.GetByCodeAsync(PermissionCodes.CashShiftManage, cancellationToken);
            if (permission is null) return Result.Failure<CashMovementDto>(ApplicationError.Conflict("No existe el permiso estable CASH.SHIFT_MANAGE."));
            await repository.AddAuthorizationAsync(new AutorizacionOperacion
            {
                Id = Guid.CreateVersion7(), UsuarioSolicitanteId = actor.UserId, UsuarioAutorizadorId = authorizer.Id,
                PermisoId = permission.Id, TipoOperacion = "MOVIMIENTO_CAJA", CorrelacionId = correlationId,
                DescripcionOperacion = "Autorización de un movimiento manual de caja.",
                MetodoAutenticacion = request.Authorization.AuthenticationMethod(),
                CredencialAutorizadorId = request.Authorization?.ResolvedCredentialId,
                Resultado = "EXITOSA", Estado = "UTILIZADA", FechaSolicitud = now.UtcDateTime,
                FechaExpiracion = now.AddMinutes(5).UtcDateTime, FechaUtilizacion = now.UtcDateTime
            }, cancellationToken);
            authorizer.RegisterSuccessfulLogin(now);
            await userRepository.UpdateAsync(authorizer, cancellationToken);
        }
        await AuditWriter.WriteCashAsync(auditRepository, clock, actor.UserId, action, nameof(MovimientoCaja), movement.Id,
            new { movement.Tipo, movement.CategoriaMovimiento, movement.Valor, movement.Concepto,
                AuthorizedBy = authorizer?.UserName, AuthorizedWith = authorizer is null ? null : request.Authorization!.UsesCredential() ? "CARNE" : "CONTRASENA" },
            correlationId, authorizer?.Id, session?.Id, shift.TerminalId, null, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return Result.Success(Map(movement));
    }

    /// <param name="administratorOnly">Solo el Administrador autoriza (movimientos de caja, 25/11/2026).</param>
    private async Task<Result<Usuario>> ValidateAuthorizerAsync(
        ActorContext actor,
        IAuthorizerCredentials? request,
        CancellationToken cancellationToken,
        bool administratorOnly = false)
    {
        if (request is null || !request.IsComplete())
            return Result.Failure<Usuario>(ApplicationError.Forbidden("Se requieren credenciales de autorización."));
        var user = await userRepository.GetByUserNameAsync(request.UserName!, cancellationToken);
        if (user is null)
            return Result.Failure<Usuario>(ApplicationError.Forbidden("El autorizador debe ser otro usuario Supervisor o Administrador, activo y con permiso vigente."));

        user = await repository.GetUserForUpdateAsync(user.Id, cancellationToken) ?? user;
        if (!user.IsActive || user.Id == actor.UserId)
            return Result.Failure<Usuario>(ApplicationError.Forbidden("El autorizador debe ser otro usuario Supervisor o Administrador, activo y con permiso vigente."));

        if (!RoleHierarchy.IsHigherThan(user.HighestRoleLevel,
            (await userRepository.GetAuthorizationSnapshotAsync(actor.UserId, cancellationToken))!.HighestRoleLevel))
            return Result.Failure<Usuario>(ApplicationError.AuthorizerRoleInsufficient());
        if (administratorOnly && user.HighestRoleLevel != RoleLevel.Administrador)
            return Result.Failure<Usuario>(ApplicationError.Forbidden("Los movimientos de caja solo los autoriza el Administrador (su carné, o su usuario y contraseña)."));
        var now = clock.UtcNow;
        if (!request.UsesCredential() && !passwordHasher.Verify(request.Password!, user.PasswordHash))
        {
            var wasLocked = user.RegisterFailedLogin(now);
            await userRepository.UpdateAsync(user, cancellationToken);
            if (wasLocked)
            {
                await AuditWriter.WriteAsync(auditRepository, clock, user.Id, AuditAction.UserLocked,
                    nameof(Usuario), user.Id,
                    new { user.UserName, FailedLoginAttempts = user.FailedLoginAttempts }, cancellationToken);
            }

            return Result.Failure<Usuario>(ApplicationError.Forbidden("El autorizador debe ser otro usuario Supervisor o Administrador, activo y con permiso vigente."));
        }

        if (!await permissionChecker.HasPermissionAsync(user.Id, PermissionCodes.CashShiftManage, cancellationToken))
            return Result.Failure<Usuario>(ApplicationError.Forbidden("El autorizador debe ser otro usuario Supervisor o Administrador, activo y con permiso vigente."));

        return Result.Success(user);
    }

    private async Task<ApplicationError?> RequireAsync(ActorContext actor, string permission, CancellationToken cancellationToken) =>
        await AuthorizationGuard.RequirePermissionAsync(permissionChecker, actor, permission, cancellationToken);

    private async Task<DateOnly> OperatingDateAsync(CancellationToken cancellationToken)
    {
        var establishment = await repository.GetEstablishmentAsync(false, cancellationToken);
        return establishment is null ? DateOnly.FromDateTime(clock.UtcNow.UtcDateTime) : ToOperatingDate(clock.UtcNow, establishment.ZonaHoraria);
    }

    private static ApplicationError? ValidateExpectedMethods(IReadOnlyCollection<ExpectedPaymentMethodAmount> methods)
    {
        if (methods.Count == 0) return ApplicationError.Conflict("Debe configurar al menos un medio de pago antes del arqueo.");
        if (methods.Count(x => x.AffectsCash) != 1)
            return ApplicationError.Conflict("Debe existir exactamente un medio de pago activo o utilizado que afecte efectivo.");
        foreach (var method in methods) CashMoney.Require(method.ExpectedAmount, allowNegative: !method.AffectsCash);
        CashMoney.Sum(methods.Select(x => x.ExpectedAmount));
        return null;
    }

    private CashStateDto MapState(Caja? cash, TurnoCaja? shift, Establecimiento establishment)
    {
        var today = ToOperatingDate(clock.UtcNow, establishment.ZonaHoraria);
        var previous = shift is not null && shift.FechaOperativa < today;
        return new(cash is null ? null : Map(cash), shift is null ? null : Map(shift), establishment.ModoTurnoPredeterminado,
            establishment.Version, previous, previous ? "Existe un turno abierto de un día anterior. Debe arquearlo y cerrarlo antes de abrir otro." : null,
            cash is not null, shift is not null, false, null);
    }

    private static CashRegisterDto Map(Caja cash) => new(cash.Id, cash.Codigo, cash.Nombre, cash.Activo, cash.Version);

    private static CashShiftDto Map(TurnoCaja shift) => new(
        shift.Id, shift.CajaId, shift.TerminalId, shift.ModoOperacion, shift.UsuarioAperturaId,
        shift.UsuarioResponsableId, shift.UsuarioCierreId, shift.FechaOperativa, Utc(shift.FechaHoraApertura),
        OptionalUtc(shift.FechaHoraCierre), shift.MontoInicial, shift.EfectivoEsperado, shift.EfectivoContado,
        shift.Diferencia, shift.DiferenciaTotal, shift.Estado, shift.Observaciones, shift.ObservacionDiferencia, shift.MotivoDiferenciaId,
        shift.AutorizacionCierre?.AutorizacionId, shift.Version);

    private static CashMovementDto Map(MovimientoCaja movement) => new(
        movement.Id, movement.TurnoCajaId, movement.UsuarioId, movement.SesionOperadorId, movement.Tipo,
        movement.CategoriaMovimiento, movement.Valor, movement.Concepto, Utc(movement.FechaHora), movement.CorrelacionId);

    private static OperatorSessionDto Map(SesionOperador session) => new(
        session.Id, session.TurnoCajaId, session.TerminalId, session.UsuarioId, session.CredencialUsuarioId,
        Utc(session.FechaInicio), Utc(session.FechaUltimoUso), OptionalUtc(session.FechaFin), session.Estado,
        session.MotivoCierre, session.CorrelacionId);

    private static CashReconciliationDto MapReconciliation(
        TurnoCaja shift,
        IReadOnlyCollection<ExpectedPaymentMethodAmount> expected,
        IReadOnlyDictionary<Guid, decimal>? counted)
    {
        var methods = expected.Select(item =>
        {
            decimal? countedAmount = counted?.GetValueOrDefault(item.PaymentMethodId);
            return new PaymentMethodReconciliationDto(item.PaymentMethodId, item.Code, item.Name, item.AffectsCash,
                item.ExpectedAmount, countedAmount, countedAmount is null ? null : CashMoney.Subtract(countedAmount.Value, item.ExpectedAmount));
        }).ToArray();
        return new CashReconciliationDto(shift.Id, shift.Version, CashMoney.Sum(methods.Select(x => x.ExpectedAmount)),
            counted is null ? null : CashMoney.Sum(methods.Select(x => x.CountedAmount!.Value)),
            counted is null ? null : CashMoney.Sum(methods.Select(x => x.Difference!.Value)), methods,
            counted is null ? null : CashMoney.Sum(methods.Where(x => x.AffectsCash).Select(x => x.Difference!.Value)));
    }

    private static string? NormalizeMode(string? mode)
    {
        if (string.IsNullOrWhiteSpace(mode)) return null;
        var normalized = mode.Trim().ToUpperInvariant();
        return normalized is CashConstants.IndividualMode or CashConstants.SharedMode ? normalized : null;
    }

    private static DateOnly ToOperatingDate(DateTimeOffset utcNow, string timeZoneId)
    {
        var timeZone = TimeZoneInfo.FindSystemTimeZoneById(timeZoneId);
        return DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(utcNow, timeZone).DateTime);
    }

    private static bool IsWholePositiveMoney(decimal value) => value > 0 && CashMoney.IsValid(value, allowNegative: false);
    private static bool IsWholeNonNegativeMoney(decimal value) => CashMoney.IsValid(value, allowNegative: false);
    private static ApplicationError Validation(string message) => ApplicationError.Validation(message);
    private static DateTimeOffset Utc(DateTime value) => new(DateTime.SpecifyKind(value, DateTimeKind.Utc));
    private static DateTimeOffset? OptionalUtc(DateTime? value) => value is null ? null : Utc(value.Value);
}
