using System.ComponentModel.DataAnnotations;
using System.Security.Claims;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.IdentityModel.Tokens;
using BlueSky.Api.Contracts;
using BlueSky.Api.Contracts.Buildings;
using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
using BlueSky.Api.Services.Buildings;
using BlueSky.Api.Services.Contracts;
using BlueSky.Api.Services.Assets;
using BlueSky.Api.Services.Identity;
using BlueSky.Api.Services.Notifications;
using BlueSky.Api.Endpoints;
using HawkN.Iso.Countries;
using HawkN.Iso.Countries.Abstractions;
using HawkN.Iso.Countries.Extensions;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata;
using Npgsql;
var builder = WebApplication.CreateBuilder(args);
var isDevelopmentEnvironment = builder.Environment.IsDevelopment();
var authenticationAuthority = builder.Configuration["Authentication:Authority"];
var authenticationAudience = builder.Configuration["Authentication:Audience"];
if (!isDevelopmentEnvironment)
{
    if (string.IsNullOrWhiteSpace(authenticationAuthority) || string.IsNullOrWhiteSpace(authenticationAudience))
        throw new InvalidOperationException("Production requires Authentication:Authority and Authentication:Audience configuration.");
    builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme).AddJwtBearer(options =>
    {
        options.Authority = authenticationAuthority;
        options.Audience = authenticationAudience;
        options.RequireHttpsMetadata = true;
        options.MapInboundClaims = false;
        options.TokenValidationParameters = new TokenValidationParameters
        {
            ValidateIssuer = true, ValidateAudience = true, ValidateLifetime = true,
            ValidateIssuerSigningKey = true, NameClaimType = "name", RoleClaimType = "roles"
        };
        options.Events = new JwtBearerEvents
        {
            OnTokenValidated = async context =>
            {
                var issuer = context.SecurityToken.Issuer;
                var subject = context.Principal?.FindFirst("sub")?.Value;
                if (string.IsNullOrWhiteSpace(issuer) || string.IsNullOrWhiteSpace(subject))
                {
                    context.Fail("The access token must contain issuer and subject claims.");
                    return;
                }
                var resolver = context.HttpContext.RequestServices.GetRequiredService<IExternalIdentityResolver>();
                var localUserId = await resolver.ResolveUserIdAsync(issuer, subject, context.HttpContext.RequestAborted);
                if (localUserId is null || localUserId == Guid.Empty)
                {
                    context.Fail("The external identity is not linked to an active BlueSky user.");
                    return;
                }
                if (context.Principal?.Identity is not ClaimsIdentity identity)
                {
                    context.Fail("The validated token principal has no claims identity.");
                    return;
                }
                foreach (var untrustedClaim in identity.FindAll("bluesky_user_id").ToArray())
                    identity.RemoveClaim(untrustedClaim);
                identity.AddClaim(new Claim("bluesky_user_id", localUserId.Value.ToString("D")));
            }
        };
    });
    builder.Services.AddAuthorization(options =>
        options.AddPolicy("BlueSkyUser", policy =>
            policy.RequireAuthenticatedUser().RequireClaim("bluesky_user_id")));
}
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
builder.Services.AddScoped<ContractRevocationService>();
var notificationsEnabled = builder.Configuration.GetValue<bool>("Notifications:Enabled");
if (!isDevelopmentEnvironment && !notificationsEnabled)
    throw new InvalidOperationException("Enable notifications for production.");
if (notificationsEnabled)
{
    var emailEndpoint = builder.Configuration["Notifications:Email:Endpoint"];
    var emailApiKey = builder.Configuration["Notifications:Email:ApiKey"];
    var emailFromAddress = builder.Configuration["Notifications:Email:FromAddress"];
    if (!Uri.TryCreate(emailEndpoint, UriKind.Absolute, out var emailProviderUri) ||
        emailProviderUri.Scheme != Uri.UriSchemeHttps ||
        string.IsNullOrWhiteSpace(emailApiKey) ||
        string.IsNullOrWhiteSpace(emailFromAddress))
        throw new InvalidOperationException("Invalid notification email provider configuration.");
    builder.Services.Configure<EmailProviderOptions>(builder.Configuration.GetSection("Notifications:Email"));
    builder.Services.AddHttpClient<EmailProviderClient>();
    builder.Services.AddScoped<ContractExpiryNotificationProcessor>();
    builder.Services.AddHostedService<ContractExpiryNotificationWorker>();
}
builder.Services.AddScoped<NotificationFailureAlertService>();
builder.Services.AddScoped<AssetRegistrationService>();
builder.Services.AddScoped<AssetListingService>();
builder.Services.AddScoped<AssetDetailsService>();
builder.Services.AddScoped<AssetUpdateService>();
builder.Services.AddScoped<AssetAssignmentService>();
builder.Services.AddScoped<IExternalIdentityResolver, ExternalIdentityResolver>();
builder.Services.AddCountryCodeService();
builder.Services.AddOpenApi();
var app = builder.Build();
if (!isDevelopmentEnvironment)
{
    app.UseAuthentication();
    app.UseAuthorization();
}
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
}
var apiGroup = app.MapGroup("/api/v1");
if (!isDevelopmentEnvironment) apiGroup.RequireAuthorization("BlueSkyUser");
apiGroup.MapNotificationFailureAlertEndpoints();
// Production identity comes from a validated JWT; Development uses the test-only acting-user header.
apiGroup.MapGet("/buildings/{buildingId:guid}/assets/{assetId:guid}", async (
  Guid buildingId,
  Guid assetId,
  HttpRequest httpRequest,
  AssetDetailsService assetService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assetService.GetAsync(
      buildingId,
      assetId,
      actingUserId.Value,
      cancellationToken);
  if (result.Succeeded)
      return Results.Ok(result.Asset);
  return result.ErrorCode switch
  {
      "forbidden" => Results.Json(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!),
          statusCode: StatusCodes.Status403Forbidden),
      "building_not_found" or "asset_not_found" => Results.NotFound(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!)),
      _ => Results.BadRequest(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!))
  };
});
// Production identity comes from a validated JWT; Development uses the test-only acting-user header.
apiGroup.MapPut("/buildings/{buildingId:guid}/assets/{assetId:guid}", async (
  Guid buildingId,
  Guid assetId,
  UpdateAssetRequest request,
  HttpRequest httpRequest,
  AssetUpdateService assetService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assetService.UpdateAsync(
      buildingId,
      assetId,
      actingUserId.Value,
      request,
      cancellationToken);
  if (result.Succeeded)
      return Results.Ok(result.Asset);
  return result.ErrorCode switch
  {
      "forbidden" => Results.Json(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!),
          statusCode: StatusCodes.Status403Forbidden),
      "building_not_found" or "asset_not_found" => Results.NotFound(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!)),
      "duplicate_asset_code" or "asset_type_in_use" => Results.Conflict(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!)),
      _ => Results.BadRequest(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!))
  };
});
// Production identity comes from a validated JWT; Development uses the test-only acting-user header.
apiGroup.MapGet("/buildings/{buildingId:guid}/assets", async (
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
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assetService.ListAsync(
      buildingId,
      actingUserId.Value,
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
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!),
          statusCode: StatusCodes.Status403Forbidden),
      "building_not_found" => Results.NotFound(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!)),
      _ => Results.BadRequest(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!))
  };
});
// Production identity comes from a validated JWT; Development uses the test-only acting-user header.
apiGroup.MapPost("/buildings/{buildingId:guid}/assets", async (
  Guid buildingId,
  CreateAssetRequest request,
  HttpRequest httpRequest,
  AssetRegistrationService assetService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assetService.RegisterAsync(
      buildingId,
      actingUserId.Value,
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
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!),
          statusCode: StatusCodes.Status403Forbidden),
      "building_not_found" => Results.NotFound(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!)),
      "duplicate_asset_code" => Results.Conflict(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!)),
      _ => Results.BadRequest(
          new ApiErrorResponse(result.ErrorCode!, result.ErrorMessage!))
  };
});
// Production identity comes from a validated JWT; Development uses the test-only acting-user header.
apiGroup.MapGet("/buildings/{buildingId:guid}/contracts/{contractId:guid}/asset-assignments", async (
  Guid buildingId,
  Guid contractId,
  HttpRequest httpRequest,
  AssetAssignmentService assignmentService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assignmentService.ListAsync(
      buildingId,
      contractId,
      actingUserId.Value,
      cancellationToken);
  if (result.Succeeded)
      return Results.Ok(result.Assignments);
  return MapAssetAssignmentError(result.ErrorCode!, result.ErrorMessage!);
});
apiGroup.MapPost("/buildings/{buildingId:guid}/contracts/{contractId:guid}/parking-assignments", async (
  Guid buildingId,
  Guid contractId,
  CreateAssetAssignmentRequest request,
  HttpRequest httpRequest,
  AssetAssignmentService assignmentService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assignmentService.AssignParkingAsync(
      buildingId,
      contractId,
      actingUserId.Value,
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
apiGroup.MapPost("/buildings/{buildingId:guid}/contracts/{contractId:guid}/storage-assignments", async (
  Guid buildingId,
  Guid contractId,
  CreateAssetAssignmentRequest request,
  HttpRequest httpRequest,
  AssetAssignmentService assignmentService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assignmentService.AssignStorageAsync(
      buildingId,
      contractId,
      actingUserId.Value,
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
apiGroup.MapPatch("/buildings/{buildingId:guid}/contracts/{contractId:guid}/parking-assignments/{assignmentId:guid}", async (
  Guid buildingId,
  Guid contractId,
  Guid assignmentId,
  CloseAssetAssignmentRequest request,
  HttpRequest httpRequest,
  AssetAssignmentService assignmentService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assignmentService.CloseParkingAsync(
      buildingId,
      contractId,
      assignmentId,
      actingUserId.Value,
      request,
      cancellationToken);
  return result.Succeeded
      ? Results.Ok(result.Assignment)
      : MapAssetAssignmentError(result.ErrorCode!, result.ErrorMessage!);
});
apiGroup.MapPatch("/buildings/{buildingId:guid}/contracts/{contractId:guid}/storage-assignments/{assignmentId:guid}", async (
  Guid buildingId,
  Guid contractId,
  Guid assignmentId,
  CloseAssetAssignmentRequest request,
  HttpRequest httpRequest,
  AssetAssignmentService assignmentService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await assignmentService.CloseStorageAsync(
      buildingId,
      contractId,
      assignmentId,
      actingUserId.Value,
      request,
      cancellationToken);
  return result.Succeeded
      ? Results.Ok(result.Assignment)
      : MapAssetAssignmentError(result.ErrorCode!, result.ErrorMessage!);
});
// Contract endpoints: production access is JWT-protected; Development uses its explicit test identity header.
apiGroup.MapPost("/buildings/{buildingId:guid}/contracts", async (
  Guid buildingId,
  CreateContractRequest request,
  HttpRequest httpRequest,
  ContractCreationService contractService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await contractService.CreateAsync(
      buildingId,
      actingUserId.Value,
      request,
      cancellationToken);
  return result.Succeeded
      ? Results.Created(
          $"/api/v1/buildings/{buildingId}/contracts/{result.Contract!.Id}",
          result.Contract)
      : MapContractError(result.ErrorCode!, result.ErrorMessage!);
});
apiGroup.MapGet("/buildings/{buildingId:guid}/contracts/{contractId:guid}", async (
  Guid buildingId,
  Guid contractId,
  HttpRequest httpRequest,
  ContractHistoryService contractService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await contractService.GetHistoryAsync(
      buildingId,
      contractId,
      actingUserId.Value,
      cancellationToken);
  return result.Succeeded
      ? Results.Ok(result.History!.Contract)
      : MapContractError(result.ErrorCode!, result.ErrorMessage!);
});
apiGroup.MapGet("/buildings/{buildingId:guid}/contracts/{contractId:guid}/history", async (
  Guid buildingId,
  Guid contractId,
  HttpRequest httpRequest,
  ContractHistoryService contractService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await contractService.GetHistoryAsync(
      buildingId,
      contractId,
      actingUserId.Value,
      cancellationToken);
  return result.Succeeded
      ? Results.Ok(result.History)
      : MapContractError(result.ErrorCode!, result.ErrorMessage!);
});
apiGroup.MapPost("/buildings/{buildingId:guid}/contracts/{contractId:guid}/revocation", async (
  Guid buildingId,
  Guid contractId,
  RevokeContractRequest request,
  HttpRequest httpRequest,
  ContractRevocationService contractService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await contractService.RevokeAsync(
      buildingId, contractId, actingUserId.Value, request, cancellationToken);
  return result.Succeeded
      ? Results.Ok(result.Contract)
      : MapContractError(result.ErrorCode!, result.ErrorMessage!);
});
apiGroup.MapPost("/buildings/{buildingId:guid}/contracts/{contractId:guid}/renewals", async (
  Guid buildingId,
  Guid contractId,
  RenewContractRequest request,
  HttpRequest httpRequest,
  ContractRenewalService contractService,
  CancellationToken cancellationToken) =>
{
  var actingUserId = ResolveActingUserId(httpRequest.HttpContext);
  if (actingUserId is null) return Results.Unauthorized();
  var result = await contractService.RenewAsync(
      buildingId,
      contractId,
      actingUserId.Value,
      request,
      cancellationToken);
  return result.Succeeded
      ? Results.Ok(result.Renewal)
      : MapContractError(result.ErrorCode!, result.ErrorMessage!);
});
    if (app.Environment.IsDevelopment())
    {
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
static Guid? ResolveActingUserId(HttpContext httpContext)
{
    var environment = httpContext.RequestServices.GetRequiredService<IHostEnvironment>();
    if (environment.IsDevelopment())
    {
        var header = httpContext.Request.Headers["X-Development-Acting-User-Id"].ToString();
        return Guid.TryParse(header, out var developmentUserId) && developmentUserId != Guid.Empty
            ? developmentUserId : null;
    }
    var claim = httpContext.User.FindFirst("bluesky_user_id")?.Value;
    return Guid.TryParse(claim, out var localUserId) && localUserId != Guid.Empty ? localUserId : null;
}
static IResult MapContractError(string errorCode, string message)
    => errorCode switch
    {
        "forbidden" => Results.Json(
            new ApiErrorResponse(errorCode, message),
            statusCode: StatusCodes.Status403Forbidden),
        "building_not_found" or "contract_not_found" or
        "apartment_not_in_building" or "issuer_not_found" or "holder_not_found" =>
            Results.NotFound(new ApiErrorResponse(errorCode, message)),
        "duplicate_contract_id" or "holder_already_has_contract" or
        "overlapping_contract_period" or "contract_revoked" or "contract_expired" =>
            Results.Conflict(new ApiErrorResponse(errorCode, message)),
        "invalid_building_timezone" =>
            Results.Json(
                new ApiErrorResponse(errorCode, message),
                statusCode: StatusCodes.Status500InternalServerError),
        _ => Results.BadRequest(new ApiErrorResponse(errorCode, message))
    };
static IResult MapAssetAssignmentError(string errorCode, string message)
    => errorCode switch
    {
        "forbidden" => Results.Json(
            new ApiErrorResponse(errorCode, message),
            statusCode: StatusCodes.Status403Forbidden),
        "building_not_found" or "contract_not_found" or
        "asset_not_found" or "assignment_not_found" =>
            Results.NotFound(new ApiErrorResponse(errorCode, message)),
        "contract_not_assignable" or "asset_type_mismatch" or
        "duplicate_asset_assignment" or "assignment_already_closed" =>
            Results.Conflict(new ApiErrorResponse(errorCode, message)),
        _ => Results.BadRequest(new ApiErrorResponse(errorCode, message))
    };
