using LojaDoImovel.Infrastructure.Data;
using LojaDoImovel.Infrastructure.Repositories.Interfaces;
using Microsoft.EntityFrameworkCore;

namespace LojaDoImovel.Infrastructure.Repositories;

public class EnterpriseRepository : IEnterpriseRepository
{
    private readonly AppDbContext _context;

    public EnterpriseRepository(AppDbContext context)
    {
        _context = context;
    }

    public async Task<IEnumerable<Enterprise>> GetAllEnterprisesAsync()
    {
        return await _context.Enterprises.Where(a => a.IsActive == true).AsNoTracking().ToListAsync();
    }

    public async Task<Enterprise?> GetEnterpriseByIdAsync(int idEnterprise)
    {
        return await _context.Enterprises.FirstOrDefaultAsync(a => a.Id == idEnterprise && a.IsActive == true);
    }

    public async Task<Enterprise?> GetEnterpriseByNameAsync(string name)
    {
        return await _context.Enterprises.FirstOrDefaultAsync(a => a.Name == name && a.IsActive == true);
    }

    public async Task<Enterprise> AddEnterpriseAsync(Enterprise enterprise)
    {
        await _context.Enterprises.AddAsync(enterprise);
        await _context.SaveChangesAsync();

        return enterprise;
    }

    public async Task<Enterprise?> UpdateEnterpriseAsync(Enterprise enterprise)
    {
        var affectedRows = await _context.Enterprises
            .Where(a => a.Id == enterprise.Id)
            .ExecuteUpdateAsync(setters => setters
                .SetProperty(a => a.Name, enterprise.Name)
                .SetProperty(a => a.Slug, enterprise.Slug)
                .SetProperty(a => a.Neighborhood, enterprise.Neighborhood)
                .SetProperty(a => a.City, enterprise.City)
                .SetProperty(a => a.State, enterprise.State));

        if (affectedRows == 0)
            return null;

        return enterprise;
    }

    public async Task<bool> UpdateEnterpriseStatusAsync(int idEnterprise, bool isActive)
    {
        var affectedRows = await _context.Enterprises
            .Where(a => a.Id == idEnterprise)
            .ExecuteUpdateAsync(setters => setters
                .SetProperty(a => a.IsActive, isActive));

        return affectedRows > 0;
    }

    public async Task<List<Enterprise>> GetAllUnactivatedEnterprisesAsync()
    {
        return await _context.Enterprises.Where(a => a.IsActive == false).AsNoTracking().ToListAsync();
    }
}
