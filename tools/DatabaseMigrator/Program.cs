using System.Text.RegularExpressions;
using Npgsql;

try
{
    var options = ParseArguments(args);
    if (options.Help)
    {
        PrintHelp();
        return;
    }

    var migrationsDirectory = ResolveMigrationsDirectory(options.MigrationsDirectory);
    var migrations = LoadMigrations(migrationsDirectory);
    var connectionString = BuildConnectionString();

    await using var connection = new NpgsqlConnection(connectionString.ConnectionString);
    await connection.OpenAsync();

    if (options.Status || options.DryRun)
    {
        var ledgerExists = await LedgerExistsAsync(connection);
        var applied = ledgerExists
            ? await LoadAppliedMigrationsAsync(connection)
            : new Dictionary<string, string>(StringComparer.Ordinal);

        ValidateLedgerConsistency(migrations, applied);
        PrintMigrationPlan(migrations, applied);

        if (options.DryRun)
            Console.WriteLine("Dry run complete. No database changes were made.");

        return;
    }

    await AcquireMigrationLockAsync(connection);
    try
    {
        await EnsureMigrationLedgerAsync(connection);

        var applied = await LoadAppliedMigrationsAsync(connection);
        ValidateLedgerConsistency(migrations, applied);

        var pending = migrations
            .Where(migration => !applied.ContainsKey(migration.Version))
            .ToArray();

        if (pending.Length == 0)
        {
            Console.WriteLine("Database is up to date. No pending migrations.");
            return;
        }

        Console.WriteLine($"Found {pending.Length} pending migration(s).");
        foreach (var migration in pending)
        {
            Console.WriteLine($"Applying {migration.FileName} ...");
            await ApplyMigrationAsync(connection, migration);
            Console.WriteLine($"Applied {migration.Version} ({migration.FileName}).");
        }

        Console.WriteLine("All pending migrations were applied successfully.");
    }
    finally
    {
        await ReleaseMigrationLockAsync(connection);
    }
}
catch (Exception exception)
{
    Console.Error.WriteLine($"Database migration failed: {exception.GetBaseException().Message}");
    Environment.ExitCode = 1;
}

static RunnerOptions ParseArguments(string[] arguments)
{
    var status = false;
    var dryRun = false;
    var help = false;
    string? migrationsDirectory = null;

    for (var index = 0; index < arguments.Length; index++)
    {
        switch (arguments[index])
        {
            case "--status":
                status = true;
                break;
            case "--dry-run":
                dryRun = true;
                break;
            case "--help":
            case "-h":
                help = true;
                break;
            case "--migrations-dir":
                if (++index >= arguments.Length || string.IsNullOrWhiteSpace(arguments[index]))
                    throw new ArgumentException("--migrations-dir requires a directory path.");
                migrationsDirectory = arguments[index];
                break;
            default:
                throw new ArgumentException($"Unknown argument '{arguments[index]}'. Use --help for usage.");
        }
    }

    if (status && dryRun)
        throw new ArgumentException("Use either --status or --dry-run, not both.");

    return new RunnerOptions(status, dryRun, help, migrationsDirectory);
}

static void PrintHelp()
{
    Console.WriteLine(
        """
        BlueSky SQL Database Migrator

        Usage:
          dotnet run --project tools/DatabaseMigrator
          dotnet run --project tools/DatabaseMigrator -- --status
          dotnet run --project tools/DatabaseMigrator -- --dry-run
          dotnet run --project tools/DatabaseMigrator -- --migrations-dir <path>

        Options:
          --status                 Show applied and pending migrations without changing the database.
          --dry-run                Show the execution plan without changing the database.
          --migrations-dir <path>  Override the default database/migrations directory.
          --help, -h               Show this help.

        Required environment variables:
          DB_HOST, DB_NAME, DB_USER, DB_PASSWORD
        Optional:
          DB_PORT (default: 5432)
        """);
}

static string ResolveMigrationsDirectory(string? configuredDirectory)
{
    if (!string.IsNullOrWhiteSpace(configuredDirectory))
    {
        var explicitPath = Path.GetFullPath(configuredDirectory);
        if (!Directory.Exists(explicitPath))
            throw new DirectoryNotFoundException($"Migration directory does not exist: {explicitPath}");
        return explicitPath;
    }

    var starts = new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory };
    foreach (var start in starts)
    {
        var current = new DirectoryInfo(start);
        while (current is not null)
        {
            var candidate = Path.Combine(current.FullName, "database", "migrations");
            if (Directory.Exists(candidate))
                return candidate;

            current = current.Parent;
        }
    }

    throw new DirectoryNotFoundException(
        "Could not locate database/migrations. Run from the repository or provide --migrations-dir.");
}

static IReadOnlyList<MigrationFile> LoadMigrations(string directory)
{
    var migrations = Directory.EnumerateFiles(directory, "*.sql", SearchOption.TopDirectoryOnly)
        .Select(MigrationFile.Parse)
        .OrderBy(migration => migration.MajorVersion)
        .ThenBy(migration => migration.Revision)
        .ToArray();

    if (migrations.Length == 0)
        throw new InvalidOperationException($"No SQL migration files were found in '{directory}'.");

    var duplicateVersion = migrations
        .GroupBy(migration => migration.Version, StringComparer.Ordinal)
        .FirstOrDefault(group => group.Count() > 1);

    if (duplicateVersion is not null)
        throw new InvalidOperationException(
            $"More than one migration file declares version '{duplicateVersion.Key}'.");

    return migrations;
}

static NpgsqlConnectionStringBuilder BuildConnectionString()
{
    static string Required(string name) =>
        Environment.GetEnvironmentVariable(name)
        ?? throw new InvalidOperationException(
            $"Required environment variable '{name}' is not configured.");

    var portText = Environment.GetEnvironmentVariable("DB_PORT") ?? "5432";
    if (!int.TryParse(portText, out var port) || port is < 1 or > 65535)
        throw new InvalidOperationException("DB_PORT must be a valid TCP port between 1 and 65535.");

    return new NpgsqlConnectionStringBuilder
    {
        Host = Required("DB_HOST"),
        Port = port,
        Database = Required("DB_NAME"),
        Username = Required("DB_USER"),
        Password = Required("DB_PASSWORD"),
        Timeout = 10,
        CommandTimeout = 120,
        ApplicationName = "BlueSky.DatabaseMigrator"
    };
}

static async Task<bool> LedgerExistsAsync(NpgsqlConnection connection)
{
    await using var command = new NpgsqlCommand(
        "SELECT to_regclass('public.schema_migrations') IS NOT NULL;",
        connection);

    return (bool)(await command.ExecuteScalarAsync() ?? false);
}

static async Task EnsureMigrationLedgerAsync(NpgsqlConnection connection)
{
    const string sql =
        """
        CREATE TABLE IF NOT EXISTS public.schema_migrations
        (
            version VARCHAR(10) PRIMARY KEY,
            filename VARCHAR(255) NOT NULL UNIQUE,
            applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
        );
        """;

    await using var command = new NpgsqlCommand(sql, connection);
    await command.ExecuteNonQueryAsync();
}

static async Task<Dictionary<string, string>> LoadAppliedMigrationsAsync(
    NpgsqlConnection connection)
{
    var applied = new Dictionary<string, string>(StringComparer.Ordinal);

    await using var command = new NpgsqlCommand(
        """
        SELECT version, filename
        FROM public.schema_migrations
        ORDER BY version;
        """,
        connection);

    await using var reader = await command.ExecuteReaderAsync();
    while (await reader.ReadAsync())
    {
        var version = reader.GetString(0);
        var filename = reader.GetString(1);

        if (!applied.TryAdd(version, filename))
            throw new InvalidOperationException(
                $"Migration ledger contains duplicate version '{version}'.");
    }

    return applied;
}

static void ValidateLedgerConsistency(
    IReadOnlyList<MigrationFile> migrations,
    IReadOnlyDictionary<string, string> applied)
{
    var filesByVersion = migrations.ToDictionary(
        migration => migration.Version,
        migration => migration.FileName,
        StringComparer.Ordinal);

    foreach (var (version, filename) in applied)
    {
        if (!filesByVersion.TryGetValue(version, out var expectedFilename))
        {
            throw new InvalidOperationException(
                $"Database records migration '{version}' ({filename}), but that migration file is absent. " +
                "Restore the original migration file before continuing.");
        }

        if (!string.Equals(filename, expectedFilename, StringComparison.Ordinal))
        {
            throw new InvalidOperationException(
                $"Migration version '{version}' is recorded as '{filename}', but the repository contains " +
                $"'{expectedFilename}'. Applied migrations must not be renamed or replaced.");
        }
    }
}

static void PrintMigrationPlan(
    IReadOnlyList<MigrationFile> migrations,
    IReadOnlyDictionary<string, string> applied)
{
    Console.WriteLine("Migration status:");
    foreach (var migration in migrations)
    {
        var isApplied = applied.ContainsKey(migration.Version);
        Console.WriteLine(
            $"  {(isApplied ? "[APPLIED]" : "[PENDING]")} {migration.Version,-10} {migration.FileName}");
    }

    Console.WriteLine(
        $"Summary: {applied.Count} applied; {migrations.Count - applied.Count} pending.");
}

static async Task AcquireMigrationLockAsync(NpgsqlConnection connection)
{
    await using var command = new NpgsqlCommand(
        $"SELECT pg_advisory_lock({MigrationLock.Namespace}, {MigrationLock.Id});",
        connection);

    await command.ExecuteScalarAsync();
}

static async Task ReleaseMigrationLockAsync(NpgsqlConnection connection)
{
    await using var command = new NpgsqlCommand(
        $"SELECT pg_advisory_unlock({MigrationLock.Namespace}, {MigrationLock.Id});",
        connection);

    await command.ExecuteScalarAsync();
}

static async Task ApplyMigrationAsync(
    NpgsqlConnection connection,
    MigrationFile migration)
{
    var sql = await File.ReadAllTextAsync(migration.FullPath);

    var leadingSql = Regex.Replace(
        sql,
        @"\A(?:\s|--[^\r\n]*(?:\r?\n|$))*",
        string.Empty);

    if (!leadingSql.StartsWith("BEGIN;", StringComparison.OrdinalIgnoreCase))
    {
        throw new InvalidOperationException(
            $"{migration.FileName} must start with BEGIN; so the migration and ledger update can be atomic.");
    }

    const string commitToken = "COMMIT;";
    var commitIndex = sql.LastIndexOf(commitToken, StringComparison.OrdinalIgnoreCase);
    var commitLineStart = commitIndex < 0 ? -1 : sql.LastIndexOf('\n', commitIndex);
    var textBeforeCommitOnLine = commitIndex < 0
        ? string.Empty
        : sql[(commitLineStart + 1)..commitIndex];

    if (commitIndex < 0
        || !string.IsNullOrWhiteSpace(textBeforeCommitOnLine)
        || !string.IsNullOrWhiteSpace(sql[(commitIndex + commitToken.Length)..]))
    {
        throw new InvalidOperationException(
            $"{migration.FileName} must end with a standalone COMMIT; statement.");
    }

    // The filenames and versions are restricted by MigrationFile.Parse to safe ASCII characters.
    // Inserting this statement before COMMIT keeps the migration and ledger row in one transaction.
    var ledgerInsert =
        $"INSERT INTO public.schema_migrations (version, filename) " +
        $"VALUES ('{migration.Version}', '{migration.FileName}');{Environment.NewLine}{Environment.NewLine}";

    var transactionalScript = sql.Insert(commitIndex, ledgerInsert);

    try
    {
        // No parameters are used because Npgsql sends this multi-statement SQL script as a simple query.
        await using var command = new NpgsqlCommand(transactionalScript, connection);
        await command.ExecuteNonQueryAsync();
    }
    catch
    {
        try
        {
            await using var rollback = new NpgsqlCommand("ROLLBACK;", connection);
            await rollback.ExecuteNonQueryAsync();
        }
        catch
        {
            // Preserve the original migration exception.
        }

        throw;
    }
}

sealed record RunnerOptions(
    bool Status,
    bool DryRun,
    bool Help,
    string? MigrationsDirectory);

sealed record MigrationFile(
    string Version,
    int MajorVersion,
    int Revision,
    string FileName,
    string FullPath)
{
    private static readonly Regex FileNamePattern = new(
        @"^(?<major>[0-9]{3,})(?:-(?<revision>[0-9]+))?_[A-Za-z0-9][A-Za-z0-9_-]*\.sql$",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);

    public static MigrationFile Parse(string fullPath)
    {
        var fileName = Path.GetFileName(fullPath);
        var match = FileNamePattern.Match(fileName);

        if (!match.Success)
        {
            throw new InvalidOperationException(
                $"Invalid migration filename '{fileName}'. Expected NNN_description.sql or NNN-N_description.sql.");
        }

        var majorText = match.Groups["major"].Value;
        var revisionText = match.Groups["revision"].Success
            ? match.Groups["revision"].Value
            : null;

        if (!int.TryParse(majorText, out var major))
            throw new InvalidOperationException($"Migration number in '{fileName}' is too large.");

        var revision = 0;
        if (revisionText is not null && !int.TryParse(revisionText, out revision))
            throw new InvalidOperationException($"Migration revision in '{fileName}' is too large.");

        var version = revisionText is null
            ? majorText
            : $"{majorText}-{revisionText}";

        if (version.Length > 10)
            throw new InvalidOperationException(
                $"Migration version '{version}' exceeds schema_migrations.version length (10).");

        return new MigrationFile(version, major, revision, fileName, fullPath);
    }
}


static class MigrationLock
{
    public const int Namespace = 164731;
    public const int Id = 1;
}
