using Npgsql;

var builder = new NpgsqlConnectionStringBuilder
{
    Host = Environment.GetEnvironmentVariable("DB_HOST"),
    Port = int.Parse(Environment.GetEnvironmentVariable("DB_PORT") ?? "5432"),
    Database = Environment.GetEnvironmentVariable("DB_NAME"),
    Username = Environment.GetEnvironmentVariable("DB_USER"),
    Password = Environment.GetEnvironmentVariable("DB_PASSWORD"),
    Timeout = 5
};

try
{
    await using var connection = new NpgsqlConnection(builder.ConnectionString);
    await connection.OpenAsync();

    await using var command = new NpgsqlCommand(
        "SELECT current_database(), current_user, version();",
        connection);

    await using var reader = await command.ExecuteReaderAsync();

    if (await reader.ReadAsync())
    {
        Console.WriteLine($"Database: {reader.GetString(0)}");
        Console.WriteLine($"User: {reader.GetString(1)}");
        Console.WriteLine($"Version: {reader.GetString(2)}");
        Console.WriteLine("PostgreSQL connection: SUCCESS");
    }
}
catch (Exception ex)
{
    Console.Error.WriteLine("PostgreSQL connection: FAILED");
    Console.Error.WriteLine(ex.Message);
    Environment.ExitCode = 1;
}
