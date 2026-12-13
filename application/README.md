# Application development

Use Node.js 22 LTS (`nvm use 22`). Copy `.env.example` to `.env` and set a local database password that is not committed. `npm ci`, `npm run lint`, `npm run test:unit`, and `npm run test:integration` are the checks. Integration tests require an isolated PostgreSQL database with a name ending `_test`.

For Docker Compose, export `DB_PASSWORD` (or load it from an ignored `.env`) before `docker compose up --build`. The API container waits for the PostgreSQL health check, runs the schema migration, then serves port 3000. PostgreSQL's host port is bound to `127.0.0.1`; its data is stored in the `postgres-data` volume.

The application DB role is distinct from the RDS master role. AWS bootstrap obtains the master and app credentials from Secrets Manager, creates/grants the runtime role using `scripts/provision-db-user.js`, then launches the app with only its limited app credential. Local Compose uses a single local credential for simplicity.

See [API reference](../docs/deployment/api.md) and [root overview](../README.md).
