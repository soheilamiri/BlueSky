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
                EF.Functions.Collate(identity.Issuer, "C") == issuer &&
                EF.Functions.Collate(identity.Subject, "C") == subject &&
                dbContext.Users.Any(user =>
                    user.Id == identity.UserId &&
                    user.Status == "active"))
            .Select(identity => (Guid?)identity.UserId)
            .SingleOrDefaultAsync(cancellationToken);
    }
}
