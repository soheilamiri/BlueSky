using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Data;

public sealed class BlueSkyDbContext(DbContextOptions<BlueSkyDbContext> options)
    : DbContext(options)
{
}
