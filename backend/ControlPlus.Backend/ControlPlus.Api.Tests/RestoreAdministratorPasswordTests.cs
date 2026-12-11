using ControlPlus.Application.Security.Contracts;
using ControlPlus.Application.Security.Ports;
using ControlPlus.Application.Security.Services;
using ControlPlus.Domain.OfficialModel;
using ControlPlus.Domain.Security.Enums;
using Xunit;
using static ControlPlus.Api.Tests.LayawayCreateServiceTests;

namespace ControlPlus.Api.Tests;

public sealed class RestoreAdministratorPasswordTests
{
    [Theory]
    [InlineData(RoleLevel.Administrador, true, true)]
    [InlineData(RoleLevel.Administrador, false, false)]
    [InlineData(RoleLevel.Supervisor, true, false)]
    [InlineData(RoleLevel.Cajero, true, false)]
    public async Task RequiresCurrentAdministratorWithBackupPermission(RoleLevel role, bool permission, bool allowed)
    {
        var user = Usuario.Create("admin-prueba", "Usuario de prueba", "hash-de-prueba", DateTimeOffset.UtcNow);
        var auth = Create(user, role, permission);
        Assert.Equal(allowed, (await auth.VerifyRestoreAdministratorAsync(user.Id, "correcta")).IsSuccess);
        Assert.Null(user.LastLoginAtUtc);
    }

    [Fact]
    public async Task FailedConfirmationsLockTheSameAccountAsLogin()
    {
        var user = Usuario.Create("admin-prueba", "Usuario de prueba", "hash-de-prueba", DateTimeOffset.UtcNow);
        var auth = Create(user, RoleLevel.Administrador, true);
        for (var i = 0; i < Usuario.MaximumFailedLoginAttempts; i++)
            Assert.True((await auth.VerifyRestoreAdministratorAsync(user.Id, "incorrecta")).IsFailure);
        Assert.True(user.IsLocked);
        Assert.True((await auth.VerifyRestoreAdministratorAsync(user.Id, "correcta")).IsFailure);
    }

    private sealed class Attempts : ILoginAttemptCoordinator
    {
        public Task<T> ExecuteAsync<T>(string normalizedUserName, Func<CancellationToken, Task<T>> operation,
            CancellationToken cancellationToken = default)
        {
            Assert.Equal("ADMIN-PRUEBA", normalizedUserName);
            return operation(cancellationToken);
        }
    }

    private static AuthenticationService Create(Usuario user, RoleLevel role, bool permission)
    {
        var snapshot = new UserAuthorizationSnapshot(user.Id, user.UserName, user.DisplayName, user.SecurityStamp,
            role, [], permission ? [new PermissionClaim(Guid.NewGuid(), PermissionCodes.BackupsManage, "Respaldos")] : []);
        var users = Stub<IUserRepository>.Create((method, args) => method.Name switch
        {
            nameof(IUserRepository.GetAuthorizationSnapshotAsync) when Equals(args![0], user.Id)
                => Task.FromResult<UserAuthorizationSnapshot?>(snapshot),
            nameof(IUserRepository.GetByIdAsync) when Equals(args![0], user.Id) => Task.FromResult<Usuario?>(user),
            nameof(IUserRepository.UpdateAsync) => Task.CompletedTask,
            _ => throw new NotSupportedException(method.Name)
        });
        return new AuthenticationService(users, Stub<IRoleRepository>.Create((m, _) => throw new NotSupportedException(m.Name)),
            Stub<IPasswordHasher>.Create((m, args) => m.Name == nameof(IPasswordHasher.Verify) &&
                Equals(args![0], "correcta") && Equals(args[1], user.PasswordHash)),
            Stub<ITokenIssuer>.Create((m, _) => throw new NotSupportedException(m.Name)),
            Stub<IAuditRepository>.Create((_, _) => Task.CompletedTask),
            Stub<IUnitOfWork>.Create((_, _) => Task.FromResult(1)),
            Stub<IClock>.Create((_, _) => DateTimeOffset.UtcNow), new Attempts());
    }
}
