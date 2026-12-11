using BlueSky.Api.Data;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Services.Identity;

public sealed class ExternalIdentityResolver(
    BlueSkyDbContext dbContext) : IExternalIdentityResolver
{
    public async Task<Guid?> ResolveUserIdAsync(
        string issuer,
        string subject,
        CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(issuer) ||
            string.IsNullOrWhiteSpace(subject))
        {
            return null;
        }

        return await dbContext.UserExternalIdentities
            .AsNoTracking()
            .Where(identity =>
                identity.Issuer == issuer &&
                identity.Subject == subject &&
                dbContext.Users.Any(user =>
                    user.Id == identity.UserId &&
                    user.Status == "active"))
            .Select(identity => (Guid?)identity.UserId)
            .SingleOrDefaultAsync(cancellationToken);
    }
}
