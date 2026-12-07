using Microsoft.EntityFrameworkCore;

namespace FieldSync.Api.Data;

public sealed class AppDbContext(DbContextOptions<AppDbContext> options)
    : DbContext(options);