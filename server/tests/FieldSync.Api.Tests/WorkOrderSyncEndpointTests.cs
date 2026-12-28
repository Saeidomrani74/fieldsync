using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Claims;
using System.Text;
using System.Text.Json;
using FieldSync.Api.Data;
using FieldSync.Api.Data.Entities;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.IdentityModel.Tokens;
using Testcontainers.PostgreSql;

namespace FieldSync.Api.Tests;

public sealed class WorkOrderSyncEndpointTests : IAsyncLifetime
{
    private const string Issuer = "FieldSync.Api.Tests";
    private const string Audience = "FieldSync.Client.Tests";
    private const string SigningKey = "saeidomranikheyrabadsaeidomranik";

    private readonly PostgreSqlContainer _postgres =
        new PostgreSqlBuilder().WithImage("postgres:18").Build();

    private WebApplicationFactory<Program> _factory = null!;
    private HttpClient _client = null!;

    public async Task InitializeAsync()
    {
        await _postgres.StartAsync();
        _factory = new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
        {
            builder.UseSetting("ConnectionStrings:Default", _postgres.GetConnectionString());
            builder.UseSetting("Jwt:Issuer", Issuer);
            builder.UseSetting("Jwt:Audience", Audience);
            builder.UseSetting("Jwt:SigningKey", SigningKey);
        });
        _client = _factory.CreateClient();

        await using var scope = _factory.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
        await db.Database.MigrateAsync();
    }

    public async Task DisposeAsync()
    {
        _client.Dispose();
        await _factory.DisposeAsync();
        await _postgres.DisposeAsync();
    }

    [Fact]
    public async Task Push_and_delta_require_authentication()
    {
        using var push = await _client.PostAsJsonAsync("/api/v1/work-orders/push", new { });
        using var delta = await _client.GetAsync("/api/v1/work-orders/delta");

        Assert.Equal(HttpStatusCode.Unauthorized, push.StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, delta.StatusCode);
    }

    [Fact]
    public async Task Repeated_create_with_same_idempotency_key_replays_response()
    {
        var ownerId = Guid.NewGuid();
        var workOrderId = Guid.NewGuid();
        var request = new
        {
            operation = "create",
            id = workOrderId,
            title = "Install",
            status = "open",
            notes = "Initial"
        };

        using var first = await PushAsync(ownerId, request, "replay-key");
        Assert.True(first.StatusCode == HttpStatusCode.OK, await first.Content.ReadAsStringAsync());
        using var firstBody = await JsonDocument.ParseAsync(await first.Content.ReadAsStreamAsync());
        using var second = await PushAsync(ownerId, request, "replay-key");
        Assert.True(second.StatusCode == HttpStatusCode.OK, await second.Content.ReadAsStringAsync());
        using var secondBody = await JsonDocument.ParseAsync(await second.Content.ReadAsStreamAsync());

        Assert.Equal(
            firstBody.RootElement.GetProperty("serverVersion").GetInt32(),
            secondBody.RootElement.GetProperty("serverVersion").GetInt32());

        await using var scope = _factory.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
        Assert.Equal(1, await db.WorkOrders.CountAsync(order => order.OwnerId == ownerId));
    }

    [Fact]
    public async Task Updates_merge_disjoint_fields_and_conflict_on_same_field()
    {
        var ownerId = Guid.NewGuid();
        var workOrderId = Guid.NewGuid();
        using var create = await PushAsync(ownerId, new
        {
            operation = "create",
            id = workOrderId,
            title = "Install",
            status = "open",
            notes = "Initial"
        }, "merge-create");
        Assert.Equal(HttpStatusCode.OK, create.StatusCode);

        using var statusUpdate = await PushAsync(ownerId, new
        {
            operation = "update",
            id = workOrderId,
            baseVersion = 1,
            status = "in-progress"
        }, "status-update");
        Assert.True(statusUpdate.StatusCode == HttpStatusCode.OK, await statusUpdate.Content.ReadAsStringAsync());

        using var notesUpdate = await PushAsync(ownerId, new
        {
            operation = "update",
            id = workOrderId,
            baseVersion = 1,
            notes = "Updated notes"
        }, "notes-update");
        Assert.True(notesUpdate.StatusCode == HttpStatusCode.OK, await notesUpdate.Content.ReadAsStringAsync());

        using var statusConflict = await PushAsync(ownerId, new
        {
            operation = "update",
            id = workOrderId,
            baseVersion = 1,
            status = "closed"
        }, "status-conflict");
        using var conflictBody = await JsonDocument.ParseAsync(await statusConflict.Content.ReadAsStreamAsync());

        Assert.Equal(HttpStatusCode.Conflict, statusConflict.StatusCode);
        Assert.Equal("in-progress", conflictBody.RootElement
            .GetProperty("serverFields").GetProperty("status").GetString());
        Assert.Contains("status", conflictBody.RootElement
            .GetProperty("serverChangedKeys").EnumerateArray()
            .Select(key => key.GetString()));

        await using var scope = _factory.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
        var savedOrder = await db.WorkOrders.SingleAsync(order => order.Id == workOrderId);
        Assert.Equal("in-progress", savedOrder.Status);
        Assert.Equal("Updated notes", savedOrder.Notes);
    }

    [Fact]
    public async Task Delta_returns_tombstone_and_preserves_cursor_when_no_rows_remain()
    {
        var ownerId = Guid.NewGuid();
        var workOrderId = Guid.NewGuid();
        using var create = await PushAsync(ownerId, new
        {
            operation = "create",
            id = workOrderId,
            title = "Install",
            status = "open",
            notes = "Initial"
        }, "delta-create");
        Assert.True(create.StatusCode == HttpStatusCode.OK, await create.Content.ReadAsStringAsync());
        using var createBody = await JsonDocument.ParseAsync(await create.Content.ReadAsStreamAsync());
        var previousSeq = createBody.RootElement.GetProperty("seq").GetInt64();

        using var delete = await PushAsync(ownerId, new
        {
            operation = "delete",
            id = workOrderId,
            baseVersion = 1
        }, "delta-delete");
        Assert.True(delete.StatusCode == HttpStatusCode.OK, await delete.Content.ReadAsStringAsync());

        using var delta = await GetDeltaAsync(ownerId, previousSeq);
        var deltaContent = await delta.Content.ReadAsStringAsync();
        Assert.True(delta.StatusCode == HttpStatusCode.OK, $"{delta.StatusCode}: {deltaContent}");
        using var deltaBody = JsonDocument.Parse(deltaContent);
        var tombstone = deltaBody.RootElement.GetProperty("items")[0];

        Assert.Equal(HttpStatusCode.OK, delta.StatusCode);
        Assert.Equal("tombstone", tombstone.GetProperty("type").GetString());
        Assert.True(tombstone.GetProperty("deletedAt").ValueKind == JsonValueKind.String);
        var latestSeq = deltaBody.RootElement.GetProperty("nextSeq").GetInt64();
        Assert.True(latestSeq > previousSeq);

        var afterSeq = latestSeq + 10;
        using var emptyDelta = await GetDeltaAsync(ownerId, afterSeq);
        var emptyDeltaContent = await emptyDelta.Content.ReadAsStringAsync();
        Assert.True(emptyDelta.StatusCode == HttpStatusCode.OK, $"{emptyDelta.StatusCode}: {emptyDeltaContent}");
        using var emptyBody = JsonDocument.Parse(emptyDeltaContent);

        Assert.Equal(afterSeq, emptyBody.RootElement.GetProperty("nextSeq").GetInt64());
        Assert.False(emptyBody.RootElement.GetProperty("hasMore").GetBoolean());
    }

    private async Task<HttpResponseMessage> PushAsync<T>(Guid ownerId, T payload, string idempotencyKey)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, "/api/v1/work-orders/push")
        {
            Content = JsonContent.Create(payload)
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", CreateToken(ownerId));
        request.Headers.Add("Idempotency-Key", idempotencyKey);
        return await _client.SendAsync(request);
    }

    private async Task<HttpResponseMessage> GetDeltaAsync(Guid ownerId, long afterSeq)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, $"/api/v1/work-orders/delta?afterSeq={afterSeq}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", CreateToken(ownerId));
        return await _client.SendAsync(request);
    }

    private static string CreateToken(Guid ownerId)
    {
        var credentials = new SigningCredentials(
            new SymmetricSecurityKey(Encoding.UTF8.GetBytes(SigningKey)),
            SecurityAlgorithms.HmacSha256);
        var token = new JwtSecurityToken(
            issuer: Issuer,
            audience: Audience,
            claims: [new Claim(JwtRegisteredClaimNames.Sub, ownerId.ToString())],
            expires: DateTime.UtcNow.AddMinutes(5),
            signingCredentials: credentials);
        return new JwtSecurityTokenHandler().WriteToken(token);
    }
}
