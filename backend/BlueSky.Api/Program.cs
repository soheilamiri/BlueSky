using System.ComponentModel.DataAnnotations;
using BlueSky.Api.Contracts.Buildings;
using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Contracts.Contracts;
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
builder.Services.AddScoped<AssetListingService>();
builder.Services.AddScoped<AssetDetailsService>();
builder.Services.AddScoped<AssetUpdateService>();
builder.Services.AddScoped<AssetAssignmentService>();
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

    // Development-only asset detail endpoint. The acting-user header is
    // accepted only in Development and must never be used as production authentication.
    app.MapGet("/api/v1/buildings/{buildingId:guid}/assets/{assetId:guid}", async (
        Guid buildingId,
        Guid assetId,
        HttpRequest httpRequest,
        AssetDetailsService assetService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assetService.GetAsync(
            buildingId,
            assetId,
            actingUserId,
            cancellationToken);

        if (result.Succeeded)
            return Results.Ok(result.Asset);

        return result.ErrorCode switch
        {
            "forbidden" => Results.Json(
                new { error = result.ErrorCode, message = result.ErrorMessage },
                statusCode: StatusCodes.Status403Forbidden),
            "building_not_found" or "asset_not_found" => Results.NotFound(
                new { error = result.ErrorCode, message = result.ErrorMessage }),
            _ => Results.BadRequest(
                new { error = result.ErrorCode, message = result.ErrorMessage })
        };
    });

    // Development-only asset update endpoint. The acting-user header is
    // accepted only in Development and must never be used as production authentication.
    app.MapPut("/api/v1/buildings/{buildingId:guid}/assets/{assetId:guid}", async (
        Guid buildingId,
        Guid assetId,
        UpdateAssetRequest request,
        HttpRequest httpRequest,
        AssetUpdateService assetService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assetService.UpdateAsync(
            buildingId,
            assetId,
            actingUserId,
            request,
            cancellationToken);

        if (result.Succeeded)
            return Results.Ok(result.Asset);

        return result.ErrorCode switch
        {
            "forbidden" => Results.Json(
                new { error = result.ErrorCode, message = result.ErrorMessage },
                statusCode: StatusCodes.Status403Forbidden),
            "building_not_found" or "asset_not_found" => Results.NotFound(
                new { error = result.ErrorCode, message = result.ErrorMessage }),
            "duplicate_asset_code" or "asset_type_in_use" => Results.Conflict(
                new { error = result.ErrorCode, message = result.ErrorMessage }),
            _ => Results.BadRequest(
                new { error = result.ErrorCode, message = result.ErrorMessage })
        };
    });

    // Development-only asset listing endpoint. The acting-user header is
    // accepted only in Development and must never be used as production authentication.
    app.MapGet("/api/v1/buildings/{buildingId:guid}/assets", async (
        Guid buildingId,
        HttpRequest httpRequest,
        AssetListingService assetService,
        CancellationToken cancellationToken,
        string? assetType = null,
        string? status = null,
        string? search = null,
        int page = 1,
        int pageSize = 50) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assetService.ListAsync(
            buildingId,
            actingUserId,
            new AssetListQuery(assetType, status, search, page, pageSize),
            cancellationToken);

        if (result.Succeeded)
        {
            httpRequest.HttpContext.Response.Headers["X-Total-Count"] =
                result.TotalCount.ToString(System.Globalization.CultureInfo.InvariantCulture);
            httpRequest.HttpContext.Response.Headers["X-Page"] =
                result.Page.ToString(System.Globalization.CultureInfo.InvariantCulture);
            httpRequest.HttpContext.Response.Headers["X-Page-Size"] =
                result.PageSize.ToString(System.Globalization.CultureInfo.InvariantCulture);
            return Results.Ok(result.Assets);
        }

        return result.ErrorCode switch
        {
            "forbidden" => Results.Json(
                new { error = result.ErrorCode, message = result.ErrorMessage },
                statusCode: StatusCodes.Status403Forbidden),
            "building_not_found" => Results.NotFound(
                new { error = result.ErrorCode, message = result.ErrorMessage }),
            _ => Results.BadRequest(
                new { error = result.ErrorCode, message = result.ErrorMessage })
        };
    });

    // Development-only asset registration endpoint. The acting-user header is
    // accepted only in Development and must never be used as production authentication.
    app.MapPost("/api/v1/buildings/{buildingId:guid}/assets", async (
        Guid buildingId,
        CreateAssetRequest request,
        HttpRequest httpRequest,
        AssetRegistrationService assetService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assetService.RegisterAsync(
            buildingId,
            actingUserId,
            request,
            cancellationToken);

        if (result.Succeeded)
        {
            return Results.Created(
                $"/api/v1/buildings/{buildingId}/assets/{result.Asset!.Id}",
                result.Asset);
        }

        return result.ErrorCode switch
        {
            "forbidden" => Results.Json(
                new { error = result.ErrorCode, message = result.ErrorMessage },
                statusCode: StatusCodes.Status403Forbidden),
            "building_not_found" => Results.NotFound(
                new { error = result.ErrorCode, message = result.ErrorMessage }),
            "duplicate_asset_code" => Results.Conflict(
                new { error = result.ErrorCode, message = result.ErrorMessage }),
            _ => Results.BadRequest(
                new { error = result.ErrorCode, message = result.ErrorMessage })
        };
    });

    // Development-only contract asset-assignment endpoints. The acting-user
    // header is accepted only in Development and is not production authentication.
    app.MapGet("/api/v1/buildings/{buildingId:guid}/contracts/{contractId:guid}/asset-assignments", async (
        Guid buildingId,
        Guid contractId,
        HttpRequest httpRequest,
        AssetAssignmentService assignmentService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assignmentService.ListAsync(
            buildingId,
            contractId,
            actingUserId,
            cancellationToken);

        if (result.Succeeded)
            return Results.Ok(result.Assignments);

        return MapAssetAssignmentError(result.ErrorCode!, result.ErrorMessage!);
    });

    app.MapPost("/api/v1/buildings/{buildingId:guid}/contracts/{contractId:guid}/parking-assignments", async (
        Guid buildingId,
        Guid contractId,
        CreateAssetAssignmentRequest request,
        HttpRequest httpRequest,
        AssetAssignmentService assignmentService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assignmentService.AssignParkingAsync(
            buildingId,
            contractId,
            actingUserId,
            request,
            cancellationToken);

        if (result.Succeeded)
        {
            return Results.Created(
                $"/api/v1/buildings/{buildingId}/contracts/{contractId}/asset-assignments",
                result.Assignment);
        }

        return MapAssetAssignmentError(result.ErrorCode!, result.ErrorMessage!);
    });

    app.MapPost("/api/v1/buildings/{buildingId:guid}/contracts/{contractId:guid}/storage-assignments", async (
        Guid buildingId,
        Guid contractId,
        CreateAssetAssignmentRequest request,
        HttpRequest httpRequest,
        AssetAssignmentService assignmentService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assignmentService.AssignStorageAsync(
            buildingId,
            contractId,
            actingUserId,
            request,
            cancellationToken);

        if (result.Succeeded)
        {
            return Results.Created(
                $"/api/v1/buildings/{buildingId}/contracts/{contractId}/asset-assignments",
                result.Assignment);
        }

        return MapAssetAssignmentError(result.ErrorCode!, result.ErrorMessage!);
    });

    app.MapPatch("/api/v1/buildings/{buildingId:guid}/contracts/{contractId:guid}/parking-assignments/{assignmentId:guid}", async (
        Guid buildingId,
        Guid contractId,
        Guid assignmentId,
        CloseAssetAssignmentRequest request,
        HttpRequest httpRequest,
        AssetAssignmentService assignmentService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assignmentService.CloseParkingAsync(
            buildingId,
            contractId,
            assignmentId,
            actingUserId,
            request,
            cancellationToken);

        return result.Succeeded
            ? Results.Ok(result.Assignment)
            : MapAssetAssignmentError(result.ErrorCode!, result.ErrorMessage!);
    });

    app.MapPatch("/api/v1/buildings/{buildingId:guid}/contracts/{contractId:guid}/storage-assignments/{assignmentId:guid}", async (
        Guid buildingId,
        Guid contractId,
        Guid assignmentId,
        CloseAssetAssignmentRequest request,
        HttpRequest httpRequest,
        AssetAssignmentService assignmentService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await assignmentService.CloseStorageAsync(
            buildingId,
            contractId,
            assignmentId,
            actingUserId,
            request,
            cancellationToken);

        return result.Succeeded
            ? Results.Ok(result.Assignment)
            : MapAssetAssignmentError(result.ErrorCode!, result.ErrorMessage!);
    });

    // Development-only contract endpoints. These routes use a test identity header;
    // production authentication and authorization must be integrated before exposure.
    app.MapPost("/api/v1/buildings/{buildingId:guid}/contracts", async (
        Guid buildingId,
        CreateContractRequest request,
        HttpRequest httpRequest,
        ContractCreationService contractService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await contractService.CreateAsync(
            buildingId,
            actingUserId,
            request,
            cancellationToken);

        return result.Succeeded
            ? Results.Created(
                $"/api/v1/buildings/{buildingId}/contracts/{result.Contract!.Id}",
                result.Contract)
            : MapContractError(result.ErrorCode!, result.ErrorMessage!);
    });

    app.MapGet("/api/v1/buildings/{buildingId:guid}/contracts/{contractId:guid}", async (
        Guid buildingId,
        Guid contractId,
        HttpRequest httpRequest,
        ContractHistoryService contractService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await contractService.GetHistoryAsync(
            buildingId,
            contractId,
            actingUserId,
            cancellationToken);

        return result.Succeeded
            ? Results.Ok(result.History!.Contract)
            : MapContractError(result.ErrorCode!, result.ErrorMessage!);
    });

    app.MapGet("/api/v1/buildings/{buildingId:guid}/contracts/{contractId:guid}/history", async (
        Guid buildingId,
        Guid contractId,
        HttpRequest httpRequest,
        ContractHistoryService contractService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await contractService.GetHistoryAsync(
            buildingId,
            contractId,
            actingUserId,
            cancellationToken);

        return result.Succeeded
            ? Results.Ok(result.History)
            : MapContractError(result.ErrorCode!, result.ErrorMessage!);
    });

    app.MapPost("/api/v1/buildings/{buildingId:guid}/contracts/{contractId:guid}/renewals", async (
        Guid buildingId,
        Guid contractId,
        RenewContractRequest request,
        HttpRequest httpRequest,
        ContractRenewalService contractService,
        CancellationToken cancellationToken) =>
    {
        var actingUserHeader = httpRequest.Headers["X-Development-Acting-User-Id"].ToString();

        if (!Guid.TryParse(actingUserHeader, out var actingUserId) ||
            actingUserId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var result = await contractService.RenewAsync(
            buildingId,
            contractId,
            actingUserId,
            request,
            cancellationToken);

        return result.Succeeded
            ? Results.Ok(result.Renewal)
            : MapContractError(result.ErrorCode!, result.ErrorMessage!);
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


static IResult MapContractError(string errorCode, string message)
    => errorCode switch
    {
        "forbidden" => Results.Json(
            new { error = errorCode, message },
            statusCode: StatusCodes.Status403Forbidden),
        "building_not_found" or "contract_not_found" or
        "apartment_not_in_building" or "issuer_not_found" or "holder_not_found" =>
            Results.NotFound(new { error = errorCode, message }),
        "duplicate_contract_id" or "holder_already_has_contract" or
        "overlapping_contract_period" =>
            Results.Conflict(new { error = errorCode, message }),
        "invalid_building_timezone" =>
            Results.Problem(
                title: "Building timezone configuration is invalid.",
                detail: message,
                statusCode: StatusCodes.Status500InternalServerError),
        _ => Results.BadRequest(new { error = errorCode, message })
    };

static IResult MapAssetAssignmentError(string errorCode, string message)
    => errorCode switch
    {
        "forbidden" => Results.Json(
            new { error = errorCode, message },
            statusCode: StatusCodes.Status403Forbidden),
        "building_not_found" or "contract_not_found" or
        "asset_not_found" or "assignment_not_found" =>
            Results.NotFound(new { error = errorCode, message }),
        "contract_not_assignable" or "asset_type_mismatch" or
        "duplicate_asset_assignment" or "assignment_already_closed" =>
            Results.Conflict(new { error = errorCode, message }),
        _ => Results.BadRequest(new { error = errorCode, message })
    };
