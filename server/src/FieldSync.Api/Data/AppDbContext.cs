using FieldSync.Api.Data.Entities;
using Microsoft.EntityFrameworkCore;

namespace FieldSync.Api.Data;

public sealed class AppDbContext(DbContextOptions<AppDbContext> options)
    : DbContext(options)
{
    public DbSet<User> Users => Set<User>();
    public DbSet<RefreshToken> RefreshTokens => Set<RefreshToken>();
    public DbSet<WorkOrder> WorkOrders => Set<WorkOrder>();
    public DbSet<IdempotencyRecord> IdempotencyRecords => Set<IdempotencyRecord>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.HasSequence<long>("work_order_seq").StartsAt(1).IncrementsBy(1);

        modelBuilder.Entity<User>(entity =>
        {
            entity.ToTable("users");
            entity.HasKey(u => u.Id);
            entity.Property(u => u.Email).HasMaxLength(320).IsRequired();
            entity.Property(u => u.EmailNormalized).HasMaxLength(320).IsRequired();
            entity.Property(u => u.PasswordHash).IsRequired();
            entity.HasIndex(u => u.EmailNormalized).IsUnique();
        });

        modelBuilder.Entity<RefreshToken>(entity =>
        {
            entity.ToTable("refresh_tokens");
            entity.HasKey(t => t.Id);
            entity.Property(t => t.TokenHash).HasMaxLength(64).IsRequired();
            entity.Property(t => t.ReplacedByTokenHash).HasMaxLength(64);
            entity.HasIndex(t => t.TokenHash).IsUnique();
            entity.HasIndex(t => t.UserId);
            entity.HasOne(t => t.User)
                .WithMany(u => u.RefreshTokens)
                .HasForeignKey(t => t.UserId)
                .OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<WorkOrder>(entity =>
        {
            entity.ToTable("work_orders");
            entity.HasKey(w => w.Id);
            entity.Property(w => w.Title).IsRequired();
            entity.Property(w => w.Status).IsRequired();
            entity.Property(w => w.Notes).IsRequired();
            entity.Property(w => w.Seq)
                .HasDefaultValueSql("nextval('work_order_seq')");
            entity.HasIndex(w => new { w.OwnerId, w.Seq });
        });

        modelBuilder.Entity<IdempotencyRecord>(entity =>
        {
            entity.ToTable("idempotency_records");
            entity.HasKey(r => r.Id);
            entity.Property(r => r.IdempotencyKey).IsRequired();
            entity.Property(r => r.ResponseJson).IsRequired();
            entity.HasIndex(r => new { r.OwnerId, r.IdempotencyKey }).IsUnique();
        });
    }
}
