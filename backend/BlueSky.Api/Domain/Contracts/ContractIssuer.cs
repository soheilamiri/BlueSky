namespace BlueSky.Api.Domain.Contracts;

public sealed class ContractIssuer
{
    public Guid Id { get; set; }

    public string Name { get; set; } = null!;

    public ICollection<Contract> Contracts { get; set; }
        = new List<Contract>();
}
