using System.Security.Claims;
using System.Text;
using System.Text.Json;
using FieldSync.Api.Data;
using FieldSync.Api.Data.Entities;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace FieldSync.Api.Sync;

public static class WorkOrderSyncEndpoints
{
    private static readonly HashSet<string> MetadataProperties =
        ["operation", "id", "baseVersion"];
    private static readonly HashSet<string> SyncFields =
        ["title", "status", "notes"];

    public static IEndpointRouteBuilder MapWorkOrderSyncEndpoints(this IEndpointRouteBuilder app)
    {
        app.MapPost("/api/v1/work-orders/push", PushWorkOrderAsync)
            .RequireAuthorization();

        app.MapGet("/api/v1/work-orders/delta", GetWorkOrderDeltaAsync)
            .RequireAuthorization();

        return app;
    }

    private static async Task<IResult> PushWorkOrderAsync(
        HttpContext context,
        AppDbContext db,
        IHubContext<SyncHub> hub,
        TimeProvider timeProvider,
        CancellationToken ct)
    {
        var idempotencyKey = context.Request.Headers["Idempotency-Key"].ToString();
        if (string.IsNullOrWhiteSpace(idempotencyKey))
            return Results.BadRequest(new { error = "Idempotency-Key header is required." });

        var ownerId = GetOwnerId(context.User);
        if (ownerId is null)
            return Results.Unauthorized();

        await using var transaction = await db.Database.BeginTransactionAsync(ct);

        var replay = await db.IdempotencyRecords
            .SingleOrDefaultAsync(record =>
                record.OwnerId == ownerId.Value && record.IdempotencyKey == idempotencyKey, ct);
        if (replay is not null)
        {
            await transaction.CommitAsync(ct);
            return JsonResponse(replay.StatusCode, replay.ResponseJson);
        }

        using var requestDocument = await JsonDocument.ParseAsync(context.Request.Body, cancellationToken: ct);
        if (requestDocument.RootElement.ValueKind != JsonValueKind.Object)
            return Results.UnprocessableEntity(new { error = "A JSON object is required." });

        var request = requestDocument.RootElement;
        var unexpectedProperty = request.EnumerateObject()
            .Select(property => property.Name)
            .FirstOrDefault(name => !MetadataProperties.Contains(name) && !SyncFields.Contains(name));
        if (unexpectedProperty is not null)
            return Results.UnprocessableEntity(new { error = $"Unsupported payload field: {unexpectedProperty}." });

        if (!TryGetString(request, "operation", out var operation) ||
            operation is not ("create" or "update" or "delete"))
        {
            return Results.UnprocessableEntity(new { error = "Operation must be create, update, or delete." });
        }

        if (!TryGetGuid(request, "id", out var workOrderId))
            return Results.UnprocessableEntity(new { error = "A valid id is required." });

        var suppliedFields = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var field in SyncFields)
        {
            if (!request.TryGetProperty(field, out var value))
                continue;
            if (value.ValueKind != JsonValueKind.String)
                return Results.UnprocessableEntity(new { error = $"{field} must be a string." });
            suppliedFields[field] = value.GetString()!;
        }

        var baseVersion = 0;
        if (request.TryGetProperty("baseVersion", out var baseVersionElement) &&
            (!baseVersionElement.TryGetInt32(out baseVersion) || baseVersion < 0))
        {
            return Results.UnprocessableEntity(new { error = "baseVersion must be a non-negative integer." });
        }

        var now = timeProvider.GetUtcNow();
        var entity = await db.WorkOrders
            .SingleOrDefaultAsync(workOrder => workOrder.OwnerId == ownerId.Value && workOrder.Id == workOrderId, ct);

        if (operation == "create" && entity is not null)
        {
            var conflict = ConflictResponse(entity, suppliedFields.Keys);
            await SaveIdempotencyRecordAsync(db, ownerId.Value, idempotencyKey, StatusCodes.Status409Conflict, conflict, now, ct);
            await transaction.CommitAsync(ct);
            return JsonResponse(StatusCodes.Status409Conflict, conflict);
        }

        if (operation != "create" && entity is null)
        {
            return Results.NotFound(new { error = "Work order was not found." });
        }

        if (operation == "update")
        {
            var changedFields = suppliedFields.Keys
                .Where(field => GetFieldVersion(entity!, field) > baseVersion)
                .ToArray();
            if (changedFields.Length > 0)
            {
                var conflict = ConflictResponse(entity!, changedFields);
                await SaveIdempotencyRecordAsync(db, ownerId.Value, idempotencyKey, StatusCodes.Status409Conflict, conflict, now, ct);
                await transaction.CommitAsync(ct);
                return JsonResponse(StatusCodes.Status409Conflict, conflict);
            }
        }

        var nextSeq = await db.Database
            .SqlQueryRaw<long>("SELECT nextval('work_order_seq') AS \"Value\"")
            .SingleAsync(ct);
        var serverVersion = entity?.ServerVersion + 1 ?? 1;

        if (operation == "create")
        {
            entity = new WorkOrder
            {
                Id = workOrderId,
                OwnerId = ownerId.Value,
                Title = suppliedFields.GetValueOrDefault("title", string.Empty),
                Status = suppliedFields.GetValueOrDefault("status", string.Empty),
                Notes = suppliedFields.GetValueOrDefault("notes", string.Empty),
                ServerVersion = serverVersion,
                Seq = nextSeq,
                UpdatedAt = now
            };
            foreach (var field in suppliedFields.Keys)
                SetFieldVersion(entity, field, serverVersion);
            db.WorkOrders.Add(entity);
        }
        else
        {
            if (operation == "update")
            {
                foreach (var (field, value) in suppliedFields)
                {
                    SetFieldValue(entity!, field, value);
                    SetFieldVersion(entity!, field, serverVersion);
                }
            }
            else
            {
                entity!.DeletedAt = now;
            }

            entity!.ServerVersion = serverVersion;
            entity.Seq = nextSeq;
            entity.UpdatedAt = now;
        }

        await db.SaveChangesAsync(ct);
        var responseJson = JsonSerializer.Serialize(new
        {
            id = entity!.Id,
            serverVersion = entity.ServerVersion,
            seq = entity.Seq,
            updatedAt = entity.UpdatedAt
        });
        await SaveIdempotencyRecordAsync(db, ownerId.Value, idempotencyKey, StatusCodes.Status200OK, responseJson, now, ct);
        await db.SaveChangesAsync(ct);
        await transaction.CommitAsync(ct);

        await hub.Clients.Group(SyncHub.UserGroup(ownerId.Value))
            .SendAsync(SyncHub.SyncHintMethod, new { latestSeq = entity.Seq }, ct);

        return JsonResponse(StatusCodes.Status200OK, responseJson);
    }

    private static async Task<IResult> GetWorkOrderDeltaAsync(
        long afterSeq,
        int? limit,
        HttpContext context,
        AppDbContext db,
        CancellationToken ct)
    {
        if (afterSeq < 0)
            return Results.BadRequest(new { error = "afterSeq must be non-negative." });

        var pageSize = Math.Clamp(limit ?? 100, 1, 200);
        var ownerId = GetOwnerId(context.User);
        if (ownerId is null)
            return Results.Unauthorized();

        var rows = await db.WorkOrders
            .AsNoTracking()
            .Where(workOrder => workOrder.OwnerId == ownerId.Value && workOrder.Seq > afterSeq)
            .OrderBy(workOrder => workOrder.Seq)
            .Take(pageSize + 1)
            .ToListAsync(ct);

        var hasMore = rows.Count > pageSize;
        var page = rows.Take(pageSize).ToArray();
        var items = page.Select(workOrder => workOrder.DeletedAt is not null
            ? (object)new
            {
                type = "tombstone",
                id = workOrder.Id,
                serverVersion = workOrder.ServerVersion,
                deletedAt = workOrder.DeletedAt
            }
            : new
            {
                type = "upsert",
                id = workOrder.Id,
                serverVersion = workOrder.ServerVersion,
                title = workOrder.Title,
                status = workOrder.Status,
                notes = workOrder.Notes,
                updatedAt = workOrder.UpdatedAt
            }).ToArray();
        var nextSeq = page.Length == 0 ? afterSeq : page[^1].Seq;

        return Results.Ok(new { items, nextSeq, hasMore });
    }

    private static Guid? GetOwnerId(ClaimsPrincipal user)
    {
        var claim = user.FindFirstValue(ClaimTypes.NameIdentifier) ?? user.FindFirstValue("sub");
        return Guid.TryParse(claim, out var ownerId) ? ownerId : null;
    }

    private static bool TryGetString(JsonElement element, string propertyName, out string value)
    {
        value = string.Empty;
        if (!element.TryGetProperty(propertyName, out var property) ||
            property.ValueKind != JsonValueKind.String)
            return false;
        value = property.GetString()!;
        return true;
    }

    private static bool TryGetGuid(JsonElement element, string propertyName, out Guid value)
    {
        value = Guid.Empty;
        return element.TryGetProperty(propertyName, out var property) &&
               property.ValueKind == JsonValueKind.String &&
               property.TryGetGuid(out value);
    }

    private static int GetFieldVersion(WorkOrder entity, string field) => field switch
    {
        "title" => entity.TitleVersion,
        "status" => entity.StatusVersion,
        "notes" => entity.NotesVersion,
        _ => throw new ArgumentOutOfRangeException(nameof(field))
    };

    private static void SetFieldValue(WorkOrder entity, string field, string value)
    {
        switch (field)
        {
            case "title": entity.Title = value; break;
            case "status": entity.Status = value; break;
            case "notes": entity.Notes = value; break;
            default: throw new ArgumentOutOfRangeException(nameof(field));
        }
    }

    private static void SetFieldVersion(WorkOrder entity, string field, int version)
    {
        switch (field)
        {
            case "title": entity.TitleVersion = version; break;
            case "status": entity.StatusVersion = version; break;
            case "notes": entity.NotesVersion = version; break;
            default: throw new ArgumentOutOfRangeException(nameof(field));
        }
    }

    private static string ConflictResponse(WorkOrder entity, IEnumerable<string> changedFields)
    {
        var keys = changedFields.ToArray();
        var serverFields = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var field in keys)
        {
            serverFields[field] = field switch
            {
                "title" => entity.Title,
                "status" => entity.Status,
                "notes" => entity.Notes,
                _ => throw new ArgumentOutOfRangeException(nameof(changedFields))
            };
        }

        return JsonSerializer.Serialize(new
        {
            serverVersion = entity.ServerVersion,
            serverFields,
            serverChangedKeys = keys,
            serverUpdatedAt = entity.UpdatedAt
        });
    }

    private static async Task SaveIdempotencyRecordAsync(
        AppDbContext db,
        Guid ownerId,
        string idempotencyKey,
        int statusCode,
        string responseJson,
        DateTimeOffset createdAt,
        CancellationToken ct)
    {
        db.IdempotencyRecords.Add(new IdempotencyRecord
        {
            Id = Guid.NewGuid(),
            OwnerId = ownerId,
            IdempotencyKey = idempotencyKey,
            StatusCode = statusCode,
            ResponseJson = responseJson,
            CreatedAt = createdAt
        });
        await db.SaveChangesAsync(ct);
    }

    private static IResult JsonResponse(int statusCode, string responseJson) =>
        Results.Content(responseJson, "application/json", Encoding.UTF8, statusCode);
}