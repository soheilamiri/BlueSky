using BlueSky.Api.Contracts.Buildings;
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
var testBuildingIds = new List<Guid>();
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

        if (user.Id == Guid.Empty || user.CreatedAt == default)
        {
            throw new InvalidOperationException(
                "PostgreSQL did not generate the expected user values.");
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
            throw new InvalidOperationException(
                "Retrieved user values did not match the inserted record.");
        }

        Console.WriteLine("USER SELECT: succeeded");
    }

    var firstAddress = CreateTestAddress(testStreetAddress);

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
                "Equivalent address values did not resolve to the same record.");
        }
    }

    Console.WriteLine("ADDRESS NORMALIZATION: succeeded");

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
            "Concurrent requests did not all resolve to the same address record.");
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
                $"Expected one address record; found {matchingAddressCount}.");
        }
    }

    Console.WriteLine("ADDRESS CONCURRENCY: succeeded (8 requests, 1 row)");

    var firstBuilding = await CreateBuildingAsync(
        options,
        testStreetAddress,
        "TEST-001");
    testBuildingIds.Add(firstBuilding.Id);

    if (firstBuilding.Status != "active" ||
        firstBuilding.Address.Id != testAddressId)
    {
        throw new InvalidOperationException(
            "First building did not use the resolved address and server-assigned active status.");
    }

    Console.WriteLine("BUILDING CREATE: succeeded (server assigned active status)");

    var secondBuilding = await CreateBuildingAsync(
        options,
        testStreetAddress.ToUpperInvariant(),
        "TEST-002");
    testBuildingIds.Add(secondBuilding.Id);

    if (secondBuilding.Address.Id != firstBuilding.Address.Id)
    {
        throw new InvalidOperationException(
            "A second plate at the same address did not reuse the address record.");
    }

    Console.WriteLine("BUILDING SAME ADDRESS / DIFFERENT PLATE: succeeded");

    await using (var dbContext = new BlueSkyDbContext(options))
    {
        var service = new BuildingCreationService(
            dbContext,
            new PhysicalAddressResolver(dbContext));

        var duplicateResult = await service.CreateAsync(
            CreateBuildingRequest(testStreetAddress, "TEST-001"),
            CancellationToken.None);

        if (duplicateResult is not null)
        {
            testBuildingIds.Add(duplicateResult.Id);
            throw new InvalidOperationException(
                "Duplicate building plate at the same address was not rejected.");
        }
    }

    Console.WriteLine("BUILDING DUPLICATE PLATE: correctly rejected");

    await using (var verificationContext = new BlueSkyDbContext(options))
    {
        var testBuildings = await verificationContext.Buildings
            .Where(building => testBuildingIds.Contains(building.Id))
            .ToListAsync();

        if (testBuildings.Count != 2 ||
            testBuildings.Any(building => building.Status != "active") ||
            testBuildings.Select(building => building.PhysicalAddressId).Distinct().Count() != 1)
        {
            throw new InvalidOperationException(
                "Building creation verification failed.");
        }
    }

    Console.WriteLine("BUILDING CREATION INTEGRATION TESTS: PASSED");
    testPassed = true;
}
finally
{
    try
    {
        await using var cleanupContext = new BlueSkyDbContext(options);

        var testBuildings = await cleanupContext.Buildings
            .Where(building => testBuildingIds.Contains(building.Id))
            .ToListAsync();

        if (testBuildings.Count > 0)
        {
            cleanupContext.Buildings.RemoveRange(testBuildings);
            await cleanupContext.SaveChangesAsync();
        }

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

        Console.WriteLine("Cleanup: test buildings, user and physical address removed");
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

static PhysicalAddress CreateTestAddress(string streetAddress) => new()
{
    CountryCode = "FI",
    PostalCode = "00100",
    City = "Helsinki",
    Region = null,
    StreetAddress = streetAddress,
    AddressLine2 = null
};

static CreateBuildingRequest CreateBuildingRequest(
    string streetAddress,
    string plateNumber) => new()
{
    Name = "Integration Test Building",
    BuildingPlateNumber = plateNumber,
    Timezone = "Europe/Helsinki",
    Address = new CreatePhysicalAddressRequest
    {
        CountryCode = "FI",
        PostalCode = "00100",
        City = "Helsinki",
        StreetAddress = streetAddress
    }
};

static async Task<BuildingResponse> CreateBuildingAsync(
    DbContextOptions<BlueSkyDbContext> options,
    string streetAddress,
    string plateNumber)
{
    await using var dbContext = new BlueSkyDbContext(options);
    var service = new BuildingCreationService(
        dbContext,
        new PhysicalAddressResolver(dbContext));

    return await service.CreateAsync(
        CreateBuildingRequest(streetAddress, plateNumber),
        CancellationToken.None)
        ?? throw new InvalidOperationException(
            "Building creation unexpectedly returned a conflict.");
}

static string GetRequiredEnvironmentVariable(string name)
{
    return Environment.GetEnvironmentVariable(name)
        ?? throw new InvalidOperationException(
            $"Required environment variable '{name}' is not configured.");
}
