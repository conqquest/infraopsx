# API reference

Base URL defaults to `http://localhost:3000`. Responses use JSON except successful task deletion (`204 No Content`). UUID identifiers are validated before SQL execution.

## Task operations

| Method/path | Request | Success |
|---|---|---|
| `GET /api/tasks` | none | `200 {"data":[...]}` |
| `GET /api/tasks/:id` | UUID path | `200 {"data": task}` |
| `POST /api/tasks` | `{"title":"...","description":"...","status":"todo"}` | `201 {"data": task}` |
| `PUT /api/tasks/:id` | at least one editable field | `200 {"data": task}` |
| `DELETE /api/tasks/:id` | UUID path | `204` |

Titles are trimmed and required (maximum 200 characters). Description is optional and capped at 5,000 characters. Status is one of `todo`, `in_progress`, `done`. Creation defaults to `todo` and an empty description. Missing task returns `404`; invalid input returns `400`; unexpected errors return a generic `500` body without database details.

Example:

```bash
curl -sS -X POST http://localhost:3000/api/tasks \
  -H 'content-type: application/json' \
  -d '{"title":"Review Terraform plan"}'
```

## Operational endpoints

- `GET /health`: process liveness, no DB query.
- `GET /ready`: performs a DB query; returns `503` when PostgreSQL is unavailable.
- `GET /version`: service name, configured application version and deployment environment.

There is no authentication in this academic task API. Do not expose it publicly with sensitive task data without adding an identity/access layer and threat review.
