using BlueSky.Api.Data;
using BlueSky.Api.Domain.Identity;
using BlueSky.Api.Services.Identity;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace BlueSky.Api.Tests.Services.Identity;

public sealed class ExternalIdentityResolverTests
{
    [Fact(DisplayName = "ID-RES-001: exact issuer and subject resolve the linked local user")]
    public Task ResolveUserIdAsync_ExactIssuerAndSubject_ReturnsUserId()
        => WithSeededIdentityAsync(async (resolver, userId, issuer, subject) =>
        {
            var result = await resolver.ResolveUserIdAsync(
                issuer, subject, CancellationToken.None);

            Assert.Equal(userId, result);
        });

    [Fact(DisplayName = "ID-RES-002: unknown issuer does not resolve a user")]
    public Task ResolveUserIdAsync_UnknownIssuer_ReturnsNull()
        => WithSeededIdentityAsync(async (resolver, _, issuer, subject) =>
        {
            var result = await resolver.ResolveUserIdAsync(
                issuer + "/unknown", subject, CancellationToken.None);

            Assert.Null(result);
        });

    [Fact(DisplayName = "ID-RES-003: unknown subject does not resolve a user")]
    public Task ResolveUserIdAsync_UnknownSubject_ReturnsNull()
        => WithSeededIdentityAsync(async (resolver, _, issuer, subject) =>
        {
            var result = await resolver.ResolveUserIdAsync(
                issuer, subject + "-unknown", CancellationToken.None);

            Assert.Null(result);
        });

    [Fact(DisplayName = "ID-RES-004: issuer comparison is case-sensitive")]
    public Task ResolveUserIdAsync_IssuerCaseMismatch_ReturnsNull()
        => WithSeededIdentityAsync(async (resolver, _, issuer, subject) =>
        {
            var result = await resolver.ResolveUserIdAsync(
                issuer.ToUpperInvariant(), subject, CancellationToken.None);

            Assert.Null(result);
        });

    [Fact(DisplayName = "ID-RES-005: subject comparison is case-sensitive")]
    public Task ResolveUserIdAsync_SubjectCaseMismatch_ReturnsNull()
        => WithSeededIdentityAsync(async (resolver, _, issuer, subject) =>
        {
            var result = await resolver.ResolveUserIdAsync(
                issuer, subject.ToUpperInvariant(), CancellationToken.None);

            Assert.Null(result);
        });

    [Fact(DisplayName = "ID-RES-006: both issuer and subject must match; no partial match resolves")]
    public Task ResolveUserIdAsync_PartialIdentityMismatch_ReturnsNull()
        => WithSeededIdentityAsync(async (resolver, _, issuer, subject) =>
        {
            var result = await resolver.ResolveUserIdAsync(
                issuer + "/different", subject + "-different", CancellationToken.None);

            Assert.Null(result);
        });

    [Fact(DisplayName = "ID-RES-007: empty issuer returns null")]
    public Task ResolveUserIdAsync_EmptyIssuer_ReturnsNull()
        => WithSeededIdentityAsync(async (resolver, _, _, subject) =>
        {
            var result = await resolver.ResolveUserIdAsync(
                "", subject, CancellationToken.None);

            Assert.Null(result);
        });

    [Fact(DisplayName = "ID-RES-008: whitespace subject returns null")]
    public Task ResolveUserIdAsync_WhitespaceSubject_ReturnsNull()
        => WithSeededIdentityAsync(async (resolver, _, issuer, _) =>
        {
            var result = await resolver.ResolveUserIdAsync(
                issuer, "   ", CancellationToken.None);

            Assert.Null(result);
        });

    [Fact(DisplayName = "ID-RES-009: an inactive local user does not resolve")]
    public Task ResolveUserIdAsync_InactiveLocalUser_ReturnsNull()
        => WithSeededIdentityAsync(
            async (resolver, _, issuer, subject) =>
            {
                var result = await resolver.ResolveUserIdAsync(
                    issuer, subject, CancellationToken.None);
                Assert.Null(result);
            },
            userStatus: "disabled");

    private static async Task WithSeededIdentityAsync(
        Func<IExternalIdentityResolver, Guid, string, string, Task> assertion,
        string userStatus = "active")
    {
        var connectionString = BuildConnectionString();
        var options = new DbContextOptionsBuilder<BlueSkyDbContext>()
            .UseNpgsql(connectionString)
            .Options;

        await using var dbContext = new BlueSkyDbContext(options);
        await dbContext.Database.OpenConnectionAsync();
        await using var transaction = await dbContext.Database.BeginTransactionAsync();

        try
        {
            var suffix = Guid.NewGuid().ToString("N");
            var userId = Guid.NewGuid();
            var issuer = $"https://identity.example.invalid/{suffix}";
            var subject = $"subject-{suffix}";

            dbContext.Users.Add(new User
            {
                Id = userId,
                Email = $"identity-resolver-{suffix}@example.invalid",
                Status = userStatus,
                CreatedAt = DateTimeOffset.UtcNow
            });

            dbContext.UserExternalIdentities.Add(new UserExternalIdentity
            {
                Id = Guid.NewGuid(),
                UserId = userId,
                Issuer = issuer,
                Subject = subject,
                CreatedAt = DateTimeOffset.UtcNow
            });

            await dbContext.SaveChangesAsync();

            var resolver = new ExternalIdentityResolver(dbContext);
            await assertion(resolver, userId, issuer, subject);
        }
        finally
        {
            await transaction.RollbackAsync();
        }
    }

    private static string BuildConnectionString()
    {
        static string Required(string name) =>
            Environment.GetEnvironmentVariable(name)
            ?? throw new InvalidOperationException(
                $"Required test database environment variable '{name}' is not configured.");

        return new NpgsqlConnectionStringBuilder
        {
            Host = Required("DB_HOST"),
            Port = int.Parse(Required("DB_PORT")),
            Database = Required("DB_NAME"),
            Username = Required("DB_USER"),
            Password = Required("DB_PASSWORD"),
            Timeout = 10,
            CommandTimeout = 20
        }.ConnectionString;
    }
}
