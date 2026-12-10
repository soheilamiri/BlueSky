using System.ComponentModel.DataAnnotations;
using BlueSky.Api.Contracts.Buildings;
using BlueSky.Api.Data;
using BlueSky.Api.Services.Buildings;
using BlueSky.Api.Services.Contracts;
using BlueSky.Api.Services.Assets;
using BlueSky.Api.Services.Identity;
using HawkN.Iso.Countries;
using HawkN.Iso.Countries.Abstractions;
using HawkN.Iso.Countries.Extensions;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata;
using Npgsql;

var builder = WebApplication.CreateBuilder(args);

var connectionString = new NpgsqlConnectionStringBuilder
{
    Host = GetRequiredEnvironmentVariable("DB_HOST"),
    Port = int.Parse(GetRequiredEnvironmentVariable("DB_PORT")),
    Database = GetRequiredEnvironmentVariable("DB_NAME"),
    Username = GetRequiredEnvironmentVariable("DB_USER"),
    Password = GetRequiredEnvironmentVariable("DB_PASSWORD")
}.ConnectionString;

builder.Services.AddDbContext<BlueSkyDbContext>(options =>
    options.UseNpgsql(connectionString));

builder.Services.AddScoped<PhysicalAddressResolver>();
builder.Services.AddScoped<BuildingCreationService>();
builder.Services.AddSingleton<TimeProvider>(TimeProvider.System);
builder.Services.AddScoped<ContractLifecycleCalculator>();
builder.Services.AddScoped<ContractCreationService>();
builder.Services.AddScoped<ContractRenewalService>();
builder.Services.AddScoped<ContractHistoryService>();
builder.Services.AddScoped<AssetRegistrationService>();
builder.Services.AddScoped<IExternalIdentityResolver, ExternalIdentityResolver>();
builder.Services.AddCountryCodeService();

builder.Services.AddOpenApi();

var app = builder.Build();

if (app.Environment.IsDevelopment())
{
    app.MapOpenApi();

    app.MapGet("/health/db", async (
        BlueSkyDbContext dbContext,
        CancellationToken cancellationToken) =>
    {
        var canConnect = await dbContext.Database.CanConnectAsync(cancellationToken);

        return canConnect
            ? Results.Ok(new { status = "Healthy", database = "Connected" })
            : Results.Problem(
                title: "Database unavailable",
                statusCode: StatusCodes.Status503ServiceUnavailable);
    });

    app.MapGet("/diagnostics/users/count", async (
        BlueSkyDbContext dbContext,
        CancellationToken cancellationToken) =>
    {
        var userCount = await dbContext.Users.CountAsync(cancellationToken);

        return Results.Ok(new { userCount });
    });

    app.MapGet("/diagnostics/ef-model", (BlueSkyDbContext dbContext) =>
    {
        var entities = dbContext.Model.GetEntityTypes()
            .Select(entity => new
            {
                Entity = entity.ClrType.Name,
                Table = entity.GetTableName(),
                Schema = entity.GetSchema()
            })
            .OrderBy(entity => entity.Table)
            .ToList();

        return Results.Ok(entities);
    });

    app.MapGet("/diagnostics/ef-model/columns", (BlueSkyDbContext dbContext) =>
    {
        var entities = dbContext.Model.GetEntityTypes()
            .Where(entity => entity.GetTableName() != null)
            .Select(entity =>
            {
                var tableName = entity.GetTableName()!;
                var schema = entity.GetSchema();
                var storeObject = StoreObjectIdentifier.Table(tableName, schema);

                return new
                {
                    Entity = entity.ClrType.Name,
                    Table = tableName,
                    Schema = schema,
                    Columns = entity.GetProperties()
                        .Select(property => new
                        {
                            Property = property.Name,
                            Column = property.GetColumnName(storeObject),
                            StoreType = property.GetColumnType()
                        })
                        .OrderBy(column => column.Column)
                        .ToList()
                };
            })
            .OrderBy(entity => entity.Table)
            .ToList();

        return Results.Ok(entities);
    });

    app.MapGet("/diagnostics/ef-model/relationships", (BlueSkyDbContext dbContext) =>
    {
        var relationships = dbContext.Model.GetEntityTypes()
            .SelectMany(entity => entity.GetForeignKeys())
            .Select(foreignKey => new
            {
                DependentEntity = foreignKey.DeclaringEntityType.ClrType.Name,
                PrincipalEntity = foreignKey.PrincipalEntityType.ClrType.Name,
                ForeignKeyProperties = foreignKey.Properties
                    .Select(property => property.Name)
                    .ToArray(),
                PrincipalKeyProperties = foreignKey.PrincipalKey.Properties
                    .Select(property => property.Name)
                    .ToArray(),
                IsRequired = foreignKey.IsRequired,
                DeleteBehavior = foreignKey.DeleteBehavior.ToString(),
                ConstraintName = foreignKey.GetConstraintName()
            })
            .OrderBy(relationship => relationship.DependentEntity)
            .ThenBy(relationship => relationship.PrincipalEntity)
            .ToList();

        return Results.Ok(relationships);
    });

    // Development-only provisioning endpoint. It is not mapped in other environments.
    app.MapPost("/api/v1/buildings", async (
        CreateBuildingRequest request,
        BuildingCreationService buildingService,
        ICountryCodeService countryCodeService,
        CancellationToken cancellationToken) =>
    {
        var validationErrors = ValidateCreateBuildingRequest(request, countryCodeService);

        if (validationErrors.Count > 0)
        {
            return Results.ValidationProblem(validationErrors);
        }

        var building = await buildingService.CreateAsync(request, cancellationToken);

        return building is null
            ? Results.Conflict(new
            {
                error = "A building with this plate number already exists at this physical address."
            })
            : Results.Created($"/api/v1/buildings/{building.Id}", building);
    });
}

app.MapGet("/health/live", () => Results.Ok(new
{
    status = "Healthy"
}));

app.Run();

static Dictionary<string, string[]> ValidateCreateBuildingRequest(
    CreateBuildingRequest request,
    ICountryCodeService countryCodeService)
{
    var validationResults = new List<ValidationResult>();

    Validator.TryValidateObject(
        request,
        new ValidationContext(request),
        validationResults,
        validateAllProperties: true);

    if (request.Address is null)
    {
        validationResults.Add(new ValidationResult(
            "Address is required.",
            [nameof(CreateBuildingRequest.Address)]));
    }
    else
    {
        Validator.TryValidateObject(
            request.Address,
            new ValidationContext(request.Address),
            validationResults,
            validateAllProperties: true);

        // The regex attribute checks Alpha-2 syntax; the country service checks assignment.
        var countryCode = request.Address.CountryCode;
        if (countryCode is { Length: 2 } &&
            countryCode.All(character => character is >= 'A' and <= 'Z'))
        {
            var countryCodeResult = countryCodeService.ValidateByCode(countryCode, out _);

            if (!countryCodeResult.IsValid)
            {
                validationResults.Add(new ValidationResult(
                    "The CountryCode field must contain an assigned ISO 3166-1 alpha-2 country code.",
                    [nameof(CreatePhysicalAddressRequest.CountryCode)]));
            }
        }
    }

    return validationResults
        .SelectMany(result =>
            (result.MemberNames.Any() ? result.MemberNames : ["request"])
                .Select(member => new
                {
                    Member = member,
                    Error = result.ErrorMessage ?? "The supplied value is invalid."
                }))
        .GroupBy(item => item.Member)
        .ToDictionary(
            group => group.Key,
            group => group.Select(item => item.Error).Distinct().ToArray());
}

static string GetRequiredEnvironmentVariable(string name)
{
    return Environment.GetEnvironmentVariable(name)
        ?? throw new InvalidOperationException(
            $"Required environment variable '{name}' is not configured.");
}
