using BlueSky.Api.Data;
using BlueSky.Api.Domain.Identity;
using Microsoft.EntityFrameworkCore;
using Npgsql;

var connectionString = new NpgsqlConnectionStringBuilder
{
    Host = GetRequiredEnvironmentVariable("DB_HOST"),
    Port = int.Parse(GetRequiredEnvironmentVariable("DB_PORT")),
    Database = GetRequiredEnvironmentVariable("DB_NAME"),
    Username = GetRequiredEnvironmentVariable("DB_USER"),
    Password = GetRequiredEnvironmentVariable("DB_PASSWORD"),
    Timeout = 5
}.ConnectionString;

var options = new DbContextOptionsBuilder<BlueSkyDbContext>()
    .UseNpgsql(connectionString)
    .Options;

var testEmail = $"efcore.integration.{Guid.NewGuid():N}@bluesky.local";
var testPassed = false;

try
{
    Guid generatedUserId;

    await using (var dbContext = new BlueSkyDbContext(options))
    {
        var user = new User
        {
            Email = testEmail,
            Status = "active"
        };

        dbContext.Users.Add(user);
        await dbContext.SaveChangesAsync();

        generatedUserId = user.Id;

        if (user.Id == Guid.Empty)
        {
            throw new InvalidOperationException("PostgreSQL did not generate the user UUID.");
        }

        if (user.CreatedAt == default)
        {
            throw new InvalidOperationException("PostgreSQL did not generate created_at.");
        }

        Console.WriteLine($"INSERT: succeeded");
        Console.WriteLine($"Generated UUID: {user.Id}");
        Console.WriteLine($"Generated created_at: {user.CreatedAt:O}");
    }

    await using (var dbContext = new BlueSkyDbContext(options))
    {
        var retrievedUser = await dbContext.Users
            .AsNoTracking()
            .SingleAsync(user => user.Id == generatedUserId);

        if (retrievedUser.Email != testEmail ||
            retrievedUser.Status != "active" ||
            retrievedUser.Id != generatedUserId ||
            retrievedUser.CreatedAt == default)
        {
            throw new InvalidOperationException("Retrieved user values did not match the inserted record.");
        }

        Console.WriteLine("SELECT: succeeded");
        Console.WriteLine($"Retrieved email: {retrievedUser.Email}");
        Console.WriteLine("EF Core integration test: PASSED");

        testPassed = true;
    }
}
finally
{
    try
    {
        await using var cleanupContext = new BlueSkyDbContext(options);

        var testUser = await cleanupContext.Users
            .SingleOrDefaultAsync(user => user.Email == testEmail);

        if (testUser is not null)
        {
            cleanupContext.Users.Remove(testUser);
            await cleanupContext.SaveChangesAsync();
        }

        Console.WriteLine(testUser is null
            ? "Cleanup: no test record remained"
            : "Cleanup: test record deleted");
    }
    catch (Exception cleanupException)
    {
        Console.Error.WriteLine($"Cleanup failed: {cleanupException.Message}");
        throw;
    }
}

if (!testPassed)
{
    Environment.ExitCode = 1;
}

static string GetRequiredEnvironmentVariable(string name)
{
    return Environment.GetEnvironmentVariable(name)
        ?? throw new InvalidOperationException(
            $"Required environment variable '{name}' is not configured.");
}
