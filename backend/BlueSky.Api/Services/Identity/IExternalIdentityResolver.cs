namespace BlueSky.Api.Services.Identity;

public interface IExternalIdentityResolver
{
    Task<Guid?> ResolveUserIdAsync(
        string issuer,
        string subject,
        CancellationToken cancellationToken);
}
