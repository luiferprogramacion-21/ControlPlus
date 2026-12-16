using ControlPlus.Application.Common;

namespace ControlPlus.Application.Security.Contracts;

/// <summary>
/// Used by the API JWT events to reject a token when its subject was disabled,
/// locked, or invalidated by a changed security stamp.
/// </summary>
public interface ICurrentUserSessionValidator
{
    Task<bool> ValidateAsync(Guid userId, string securityStamp, CancellationToken cancellationToken = default);
}

/// <summary>
/// Resolves authorization from the current persistence state. API authorization handlers use it
/// instead of trusting permissions embedded in an old access token.
/// </summary>
public interface IPermissionChecker
{
    Task<bool> HasPermissionAsync(Guid userId, string permissionCode, CancellationToken cancellationToken = default);
}

public interface IAuthenticationService
{
    Task<Result<UserDto>> SetupFirstAdministratorAsync(
        SetupFirstAdministratorRequest request,
        CancellationToken cancellationToken = default);

    Task<Result<AuthenticationResult>> LoginAsync(
        LoginRequest request,
        CancellationToken cancellationToken = default);

    Task<Result> VerifyRestoreAdministratorAsync(Guid sessionUserId, string password,
        CancellationToken cancellationToken = default);

    Task<Result> VerifyOwnerPasswordAsync(Guid userId, string password, CancellationToken cancellationToken);

    Task<Result> RecoverInitialAdministratorAsync(
        RecoverInitialAdministratorRequest request,
        CancellationToken cancellationToken = default);

    /// <summary>
    /// Emite un token nuevo, con la duración configurada, para la sesión vigente de <paramref name="userId"/>. La
    /// validación del token actual (usuario activo, no bloqueado y sello de seguridad vigente) ya ocurrió al autenticar
    /// la solicitud; aquí se exige además un rol activo, igual que al iniciar sesión.
    /// </summary>
    Task<Result<AuthenticationResult>> RenewAsync(Guid userId, bool passwordChangeRequired = false,
        CancellationToken cancellationToken = default);

    /// <summary>
    /// Cambia la contraseña propia cuando la sesión lo exige (decisión del 19 de noviembre de 2026: 4 números para todos).
    /// Comprueba la actual, exige la regla vigente y una distinta; devuelve una sesión nueva sin la restricción.
    /// </summary>
    Task<Result<AuthenticationResult>> ChangeRequiredPasswordAsync(Guid userId, ChangeRequiredPasswordRequest request,
        CancellationToken cancellationToken = default);
}
