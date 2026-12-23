using FieldSync.Api.Data;
using FieldSync.Api.Data.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace FieldSync.Api.Auth;

public static class AuthEndpoints
{
    public sealed record AuthCredentialsRequest(string Email, string Password);
    public sealed record RefreshRequest(string RefreshToken);
    public sealed record AuthResponse(string AccessToken, string RefreshToken, DateTimeOffset ExpiresAt);

    public static IEndpointRouteBuilder MapAuthEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/v1/auth");

        group.MapPost("/register", async (
            AuthCredentialsRequest req,
            AppDbContext db,
            JwtTokenService tokens,
            IOptions<JwtOptions> jwtOptions,
            TimeProvider timeProvider,
            CancellationToken ct) =>
        {
            var email = req.Email?.Trim() ?? string.Empty;
            if (string.IsNullOrWhiteSpace(email) || string.IsNullOrEmpty(req.Password) || req.Password.Length < 8)
                return Results.BadRequest(new { error = "Valid email and password (min 8 chars) are required." });

            var normalized = email.ToLowerInvariant();
            if (await db.Users.AnyAsync(u => u.EmailNormalized == normalized, ct))
                return Results.Conflict(new { error = "Email already registered." });

            var now = timeProvider.GetUtcNow();
            var user = new User
            {
                Id = Guid.NewGuid(),
                Email = email,
                EmailNormalized = normalized,
                PasswordHash = PasswordHasher.Hash(req.Password),
                CreatedAt = now
            };

            var (rawRefresh, refreshEntity) = NewRefreshToken(user.Id, now, jwtOptions.Value.RefreshTokenDays);
            db.Users.Add(user);
            db.RefreshTokens.Add(refreshEntity);
            await db.SaveChangesAsync(ct);

            var (accessToken, expiresAt) = tokens.CreateAccessToken(user);
            return Results.Created("/api/v1/auth/me", new AuthResponse(accessToken, rawRefresh, expiresAt));
        });

        group.MapPost("/login", async (
            AuthCredentialsRequest req,
            AppDbContext db,
            JwtTokenService tokens,
            IOptions<JwtOptions> jwtOptions,
            TimeProvider timeProvider,
            CancellationToken ct) =>
        {
            var normalized = (req.Email?.Trim() ?? string.Empty).ToLowerInvariant();
            var user = await db.Users.SingleOrDefaultAsync(u => u.EmailNormalized == normalized, ct);
            if (user is null || !PasswordHasher.Verify(req.Password ?? string.Empty, user.PasswordHash))
                return Results.Unauthorized();

            var now = timeProvider.GetUtcNow();
            var (rawRefresh, refreshEntity) = NewRefreshToken(user.Id, now, jwtOptions.Value.RefreshTokenDays);
            db.RefreshTokens.Add(refreshEntity);
            await db.SaveChangesAsync(ct);

            var (accessToken, expiresAt) = tokens.CreateAccessToken(user);
            return Results.Ok(new AuthResponse(accessToken, rawRefresh, expiresAt));
        });

        group.MapPost("/refresh", async (
            RefreshRequest req,
            AppDbContext db,
            JwtTokenService tokens,
            IOptions<JwtOptions> jwtOptions,
            TimeProvider timeProvider,
            CancellationToken ct) =>
        {
            if (string.IsNullOrWhiteSpace(req.RefreshToken))
                return Results.Unauthorized();

            var now = timeProvider.GetUtcNow();
            var hash = RefreshTokenHelper.HashToken(req.RefreshToken);
            var existing = await db.RefreshTokens
                .Include(t => t.User)
                .SingleOrDefaultAsync(t => t.TokenHash == hash, ct);

            if (existing is null)
                return Results.Unauthorized();

            if (existing.RevokedAt is not null)
            {
                // Reuse detected: revoke all active tokens for this user.
                var active = await db.RefreshTokens
                    .Where(t => t.UserId == existing.UserId && t.RevokedAt == null)
                    .ToListAsync(ct);
                foreach (var token in active)
                    token.RevokedAt = now;
                await db.SaveChangesAsync(ct);
                return Results.Unauthorized();
            }

            if (existing.ExpiresAt <= now)
                return Results.Unauthorized();

            var (newRaw, newEntity) = NewRefreshToken(existing.UserId, now, jwtOptions.Value.RefreshTokenDays);
            existing.RevokedAt = now;
            existing.ReplacedByTokenHash = newEntity.TokenHash;
            db.RefreshTokens.Add(newEntity);
            await db.SaveChangesAsync(ct);

            var (accessToken, expiresAt) = tokens.CreateAccessToken(existing.User);
            return Results.Ok(new AuthResponse(accessToken, newRaw, expiresAt));
        });

        return app;
    }

    private static (string Raw, RefreshToken Entity) NewRefreshToken(Guid userId, DateTimeOffset now, int days)
    {
        var raw = RefreshTokenHelper.GenerateRawToken();
        var entity = new RefreshToken
        {
            Id = Guid.NewGuid(),
            UserId = userId,
            TokenHash = RefreshTokenHelper.HashToken(raw),
            CreatedAt = now,
            ExpiresAt = now.AddDays(days)
        };
        return (raw, entity);
    }
}
