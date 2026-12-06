using BlueSky.Api.Contracts.Buildings;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace BlueSky.Api.Services.Buildings;

public sealed class BuildingCreationService(
    BlueSkyDbContext dbContext,
    PhysicalAddressResolver addressResolver)
{
    public async Task<BuildingResponse?> CreateAsync(
        CreateBuildingRequest request,
        CancellationToken cancellationToken)
    {
        await using var transaction =
            await dbContext.Database.BeginTransactionAsync(cancellationToken);

        var addressId = await addressResolver.ResolveIdAsync(
            new PhysicalAddress
            {
                CountryCode = request.Address.CountryCode,
                PostalCode = request.Address.PostalCode,
                City = request.Address.City,
                Region = request.Address.Region,
                StreetAddress = request.Address.StreetAddress,
                AddressLine2 = request.Address.AddressLine2
            },
            cancellationToken);

        var building = new Building
        {
            PhysicalAddressId = addressId,
            Name = request.Name.Trim(' '),
            BuildingPlateNumber = request.BuildingPlateNumber.Trim(' '),
            Status = "active",
            Timezone = request.Timezone.Trim(' ')
        };

        dbContext.Buildings.Add(building);

        try
        {
            await dbContext.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateException exception)
            when (exception.GetBaseException() is PostgresException postgresException
                  && postgresException.SqlState == PostgresErrorCodes.UniqueViolation
                  && postgresException.ConstraintName == "uq_buildings_address_plate")
        {
            await transaction.RollbackAsync(cancellationToken);
            return null;
        }

        var address = await dbContext.PhysicalAddresses
            .AsNoTracking()
            .SingleAsync(item => item.Id == addressId, cancellationToken);

        await transaction.CommitAsync(cancellationToken);

        return new BuildingResponse(
            building.Id,
            building.Name,
            building.BuildingPlateNumber,
            building.Status,
            building.Timezone,
            building.CreatedAt,
            new PhysicalAddressResponse(
                address.Id,
                address.CountryCode,
                address.PostalCode,
                address.City,
                address.Region,
                address.StreetAddress,
                address.AddressLine2));
    }
}
