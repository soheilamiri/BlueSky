using BlueSky.Api.Data;
using BlueSky.Api.Domain.Buildings;
using BlueSky.Api.Domain.Identity;
using BlueSky.Api.Services.Buildings;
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
var addressToken = Guid.NewGuid().ToString("N");
var testStreetAddress = $"Integration Test Street {addressToken}";
Guid? testAddressId = null;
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

        Console.WriteLine("USER INSERT: succeeded");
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

        Console.WriteLine("USER SELECT: succeeded");
    }

    var firstAddress = new PhysicalAddress
    {
        CountryCode = "FI",
        PostalCode = "00100",
        City = "Helsinki",
        Region = null,
        StreetAddress = testStreetAddress,
        AddressLine2 = null
    };

    await using (var dbContext = new BlueSkyDbContext(options))
    {
        var resolver = new PhysicalAddressResolver(dbContext);
        testAddressId = await resolver.ResolveIdAsync(
            firstAddress,
            CancellationToken.None);
    }

    if (testAddressId == Guid.Empty)
    {
        throw new InvalidOperationException("Address resolver returned an empty UUID.");
    }

    Console.WriteLine($"ADDRESS INSERT/RESOLVE: succeeded ({testAddressId})");

    // Case differences and NULL/empty optional values must resolve to the same row.
    await using (var dbContext = new BlueSkyDbContext(options))
    {
        var resolver = new PhysicalAddressResolver(dbContext);
        var equivalentAddressId = await resolver.ResolveIdAsync(
            new PhysicalAddress
            {
                CountryCode = "fi",
                PostalCode = "00100",
                City = "HELSINKI",
                Region = "",
                StreetAddress = testStreetAddress.ToUpperInvariant(),
                AddressLine2 = "   "
            },
            CancellationToken.None);

        if (equivalentAddressId != testAddressId)
        {
            throw new InvalidOperationException(
                "Equivalent address values did not resolve to the same physical-address record.");
        }
    }

    Console.WriteLine("ADDRESS NORMALIZATION: succeeded");

    // Independent DbContext instances simulate simultaneous API requests.
    var concurrentResults = await Task.WhenAll(
        Enumerable.Range(0, 8).Select(async index =>
        {
            await using var dbContext = new BlueSkyDbContext(options);
            var resolver = new PhysicalAddressResolver(dbContext);

            return await resolver.ResolveIdAsync(
                new PhysicalAddress
                {
                    CountryCode = index % 2 == 0 ? "FI" : "fi",
                    PostalCode = "00100",
                    City = index % 2 == 0 ? "Helsinki" : "HELSINKI",
                    Region = index % 2 == 0 ? null : "",
                    StreetAddress = index % 2 == 0
                        ? testStreetAddress
                        : testStreetAddress.ToUpperInvariant(),
                    AddressLine2 = index % 2 == 0 ? null : " "
                },
                CancellationToken.None);
        }));

    if (concurrentResults.Any(id => id != testAddressId))
    {
        throw new InvalidOperationException(
            "Concurrent requests did not all resolve to the same physical-address record.");
    }

    await using (var verificationContext = new BlueSkyDbContext(options))
    {
        var matchingAddressCount = await verificationContext.PhysicalAddresses
            .CountAsync(address =>
                address.CountryCode.ToLower() == "fi" &&
                address.City.ToLower() == "helsinki" &&
                address.StreetAddress.ToLower() == testStreetAddress.ToLower());

        if (matchingAddressCount != 1)
        {
            throw new InvalidOperationException(
                $"Expected exactly one physical-address record; found {matchingAddressCount}.");
        }
    }

    Console.WriteLine("ADDRESS CONCURRENCY: succeeded (8 requests, 1 row)");
    Console.WriteLine("EF Core and address resolver integration tests: PASSED");

    testPassed = true;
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

        if (testAddressId.HasValue)
        {
            var testAddress = await cleanupContext.PhysicalAddresses
                .SingleOrDefaultAsync(address => address.Id == testAddressId.Value);

            if (testAddress is not null)
            {
                cleanupContext.PhysicalAddresses.Remove(testAddress);
                await cleanupContext.SaveChangesAsync();
            }
        }

        Console.WriteLine("Cleanup: test user and physical address removed");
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
