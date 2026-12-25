using FieldSync.Api.Data;
using Microsoft.EntityFrameworkCore;
using System.Text;
using FieldSync.Api.Auth;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.IdentityModel.Tokens;
using FieldSync.Api.Sync;

var builder = WebApplication.CreateBuilder(args);

var connectionString = builder.Configuration.GetConnectionString("Default");
if (string.IsNullOrWhiteSpace(connectionString))
{
    throw new InvalidOperationException("ConnectionStrings:Default is not configured.");
}

builder.Services.AddDbContext<AppDbContext>(options =>
    options.UseNpgsql(connectionString));

builder.Services.AddScoped<IDatabaseHealthProbe, EfDatabaseHealthProbe>();




builder.WebHost.UseSetting("Jwt:Issuer", "FieldSync.Api.Tests");
builder.WebHost.UseSetting("Jwt:Audience", "FieldSync.Client.Tests");
builder.WebHost.UseSetting("Jwt:SigningKey", "saeidomranikheyrabadsaeidomranik");



builder.Services.AddSingleton(TimeProvider.System);
builder.Services.AddOptions<JwtOptions>()
    .BindConfiguration(JwtOptions.SectionName)
    .Validate(o => !string.IsNullOrWhiteSpace(o.Issuer) && !string.IsNullOrWhiteSpace(o.Audience),
        "Jwt:Issuer and Jwt:Audience are required.")
    .Validate(o => o.SigningKey.Length >= 32,
        "Jwt:SigningKey must be at least 32 characters.")
    .ValidateOnStart();

builder.Services.AddSingleton<JwtTokenService>();

builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(options =>
    {
        options.Events = new JwtBearerEvents
        {
            OnMessageReceived = context =>
            {
                var token = context.Request.Query["access_token"];
                if (!string.IsNullOrEmpty(token) &&
                    context.HttpContext.Request.Path.StartsWithSegments(SyncHub.HubPath))
                {
                    context.Token = token;
                }

                return Task.CompletedTask;
            }
        };
    });

builder.Services.AddOptions<JwtBearerOptions>(JwtBearerDefaults.AuthenticationScheme)
    .Configure<Microsoft.Extensions.Options.IOptions<JwtOptions>>((bearer, jwtOpts) =>
    {
        var o = jwtOpts.Value;
        bearer.TokenValidationParameters = new TokenValidationParameters
        {
            ValidateIssuer = true,
            ValidIssuer = o.Issuer,
            ValidateAudience = true,
            ValidAudience = o.Audience,
            ValidateLifetime = true,
            ValidateIssuerSigningKey = true,
            IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(o.SigningKey)),
            ClockSkew = TimeSpan.FromSeconds(30)
        };
    });

builder.Services.AddAuthorization();
builder.Services.AddSignalR();





var app = builder.Build();











app.UseAuthentication();
app.UseAuthorization();
app.MapAuthEndpoints();
app.MapHub<SyncHub>(SyncHub.HubPath);
app.MapWorkOrderSyncEndpoints();
















app.MapGet("/health", async (IDatabaseHealthProbe probe, CancellationToken ct) =>
{
    var canConnect = await probe.CanConnectAsync(ct);
    return canConnect
        ? Results.Ok(new { status = "healthy", database = "connected" })
        : Results.Json(
            new { status = "unhealthy", database = "disconnected" },
            statusCode: StatusCodes.Status503ServiceUnavailable);
});

app.Run();

public partial class Program;