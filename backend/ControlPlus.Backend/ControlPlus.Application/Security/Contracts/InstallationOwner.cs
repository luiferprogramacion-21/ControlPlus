namespace ControlPlus.Application.Security.Contracts;

public sealed record InstallationOwner(Guid? UserId)
{
    public bool Matches(Guid id) => id != Guid.Empty && UserId == id;
}
