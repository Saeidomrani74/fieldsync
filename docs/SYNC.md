# FieldSync v1 Sync Design

## Local Drift tables

- **`work_orders`**: `id` (UUID), `title`, `status`, `notes`, `server_version`, `updated_at`, `deleted_at` (tombstone), `sync_state` (`synced` | `pending` | `conflict`).
- **`outbox`**: `id`, `idempotency_key` (unique UUID), `entity_type`, `entity_id`, `op` (`create` | `update` | `delete`), `base_version`, `changed_fields_json`, `status` (`pending` | `in_flight` | `poison`), `retry_count`, `last_error`, `next_retry_at`, `created_at`.
- **`sync_meta`**: `key` (for example `last_seq`), `value`.

## Atomic write rule

Write a local entity change and its corresponding outbox row in the same SQLite transaction. If either write fails, roll back both so local edits cannot become detached from their sync operation.

## Push & poison messages

Push queued operations with their `Idempotency-Key`. Retry network errors and 5xx responses with backoff; mark permanent 4xx responses other than 409 as `poison` and continue processing later queue items. Handle 409 using the conflict policy below.

On startup, reset any outbox rows left `in_flight` back to `pending` so an app killed mid-push cannot leave them stuck.

Transient retries use exponential backoff starting at 2 seconds and doubling to a 60-second cap. After 5 transient failures, mark the row `poison`. Preserve FIFO order for each entity: a delayed, in-flight, or poisoned earlier operation blocks later operations for that entity, while unrelated entities can continue.

## Delta-pull & tombstones

Request `GET /sync/changes?since=<last_seq>`. In one SQLite transaction, apply returned upserts and `deleted_at` tombstones, then update `sync_meta.last_seq`; commit all changes together.

## Conflict policy

For `WorkOrder` v1, track changes to `title`, `status`, and `notes`, and send only changed fields so edits to independent fields can merge—for example, preserve a technician's changed `notes` alongside the server's changed `status`. If both sides changed the same field, or a change affects an untracked or complex field, use server-wins: apply the server value and surface the conflict to the user rather than silently overwriting it.

## Sequence diagram (Mermaid)

```mermaid
sequenceDiagram
    actor Technician
    participant UI
    participant DB as Local Drift DB
    participant Sync as Sync service
    participant API as Server API

    Technician->>UI: Edit work order offline
    UI->>DB: Transaction: update work_orders + insert outbox
    Note over DB: Both writes commit or both roll back

    UI->>Sync: Start sync
    Sync->>DB: Read pending outbox items
    loop Each push item
        Sync->>API: Push with Idempotency-Key + base_version + changed fields
        alt Accepted
            API-->>Sync: Success + new server version
            Sync->>DB: Mark item complete; update work_order
        else Network error or 5xx
            API-->>Sync: Retryable failure
            Sync->>DB: Keep pending; increment retry_count
        else Permanent 4xx other than 409
            API-->>Sync: Permanent failure
            Sync->>DB: Mark item poison; continue queue
        else 409 same-field conflict
            API-->>Sync: Conflict + current server row
            Sync->>DB: Apply server-wins; mark conflict for user
        end
    end

    Sync->>DB: Read last_seq
    Sync->>API: GET /sync/changes?since=last_seq
    API-->>Sync: Upserts + tombstones + new sequence
    Sync->>DB: Transaction: apply changes + update last_seq
```
