using BlueSky.Api.Data;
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
}

app.MapGet("/health/live", () => Results.Ok(new
{
    status = "Healthy"
}));

app.Run();

static string GetRequiredEnvironmentVariable(string name)
{
    return Environment.GetEnvironmentVariable(name)
        ?? throw new InvalidOperationException(
            $"Required environment variable '{name}' is not configured.");
}
