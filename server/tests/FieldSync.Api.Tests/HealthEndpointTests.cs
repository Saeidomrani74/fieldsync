using System.Net;
using System.Net.Http.Json;
using FieldSync.Api.Data;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;

namespace FieldSync.Api.Tests;

public sealed class HealthEndpointTests
{
    [Fact]
    public async Task Health_returns_200_when_database_is_reachable()
    {
        await using var factory = CreateFactory(canConnect: true);
        using var client = factory.CreateClient();

        var response = await client.GetAsync("/health");
        var body = await response.Content.ReadFromJsonAsync<HealthPayload>();

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("healthy", body?.Status);
        Assert.Equal("connected", body?.Database);
    }

    [Fact]
    public async Task Health_returns_503_when_database_is_unreachable()
    {
        await using var factory = CreateFactory(canConnect: false);
        using var client = factory.CreateClient();

        var response = await client.GetAsync("/health");
        var body = await response.Content.ReadFromJsonAsync<HealthPayload>();

        Assert.Equal(HttpStatusCode.ServiceUnavailable, response.StatusCode);
        Assert.Equal("unhealthy", body?.Status);
        Assert.Equal("disconnected", body?.Database);
    }

    private static WebApplicationFactory<Program> CreateFactory(bool canConnect) =>
        new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
                {
                    builder.UseSetting("ConnectionStrings:Default", "Host=127.0.0.1;Port=5432;Database=test;Username=test;Password=test");
                    builder.UseSetting("Jwt:Issuer", "FieldSync.Api.Tests");
                    builder.UseSetting("Jwt:Audience", "FieldSync.Client.Tests");
                    builder.UseSetting("Jwt:SigningKey", "health-test-signing-key-must-be-at-least-32-characters");
                    builder.ConfigureServices(services =>
                    {
                        services.RemoveAll<IDatabaseHealthProbe>();
                        services.AddScoped<IDatabaseHealthProbe>(_ => new FakeDatabaseHealthProbe(canConnect));
                    });
                });

    private sealed class FakeDatabaseHealthProbe(bool canConnect) : IDatabaseHealthProbe
    {
        public Task<bool> CanConnectAsync(CancellationToken ct) => Task.FromResult(canConnect);
    }

    private sealed record HealthPayload(string Status, string Database);
}
