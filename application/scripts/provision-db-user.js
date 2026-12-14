import pg from 'pg';
import { readdir, readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const required = ['DB_HOST', 'DB_PORT', 'DB_NAME', 'ADMIN_DB_USER', 'ADMIN_DB_PASSWORD', 'APP_DB_USER', 'APP_DB_PASSWORD'];
const missing = required.filter((name) => !process.env[name]);
if (missing.length) throw new Error(`Missing database provisioning settings: ${missing.join(', ')}`);

const admin = new pg.Pool({
  host: process.env.DB_HOST,
  port: Number(process.env.DB_PORT),
  database: process.env.DB_NAME,
  user: process.env.ADMIN_DB_USER,
  password: process.env.ADMIN_DB_PASSWORD,
  max: 1,
  connectionTimeoutMillis: 5000,
  ssl: { rejectUnauthorized: true },
});

try {
  const client = await admin.connect();
  try {
    await client.query('SELECT pg_advisory_lock(781245190)');
    const roleSql = await client.query("SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', $1::text, $2::text) WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = $1::text)", [process.env.APP_DB_USER, process.env.APP_DB_PASSWORD]);
    if (roleSql.rows[0]) await client.query(roleSql.rows[0].format);
    const passwordSql = await client.query("SELECT format('ALTER ROLE %I LOGIN PASSWORD %L', $1::text, $2::text)", [process.env.APP_DB_USER, process.env.APP_DB_PASSWORD]);
    await client.query(passwordSql.rows[0].format);

    await client.query('CREATE TABLE IF NOT EXISTS schema_migrations (name TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW())');
    const migrationDir = fileURLToPath(new URL('../migrations/', import.meta.url));
    const files = (await readdir(migrationDir)).filter((file) => file.endsWith('.sql')).sort();
    for (const name of files) {
      const alreadyApplied = await client.query('SELECT 1 FROM schema_migrations WHERE name = $1', [name]);
      if (alreadyApplied.rowCount) continue;
      const sql = await readFile(path.join(migrationDir, name), 'utf8');
      await client.query('BEGIN');
      try {
        await client.query(sql);
        await client.query('INSERT INTO schema_migrations (name) VALUES ($1)', [name]);
        await client.query('COMMIT');
      } catch (error) {
        await client.query('ROLLBACK');
        throw error;
      }
    }
    const connectSql = await client.query("SELECT format('GRANT CONNECT ON DATABASE %I TO %I', $1::text, $2::text)", [process.env.DB_NAME, process.env.APP_DB_USER]);
    await client.query(connectSql.rows[0].format);
    const usageSql = await client.query("SELECT format('GRANT USAGE ON SCHEMA public TO %I', $1::text)", [process.env.APP_DB_USER]);
    await client.query(usageSql.rows[0].format);
    const dmlSql = await client.query("SELECT format('GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE tasks TO %I', $1::text)", [process.env.APP_DB_USER]);
    await client.query(dmlSql.rows[0].format);
    await client.query('SELECT pg_advisory_unlock(781245190)');
  } finally {
    client.release();
  }
  process.stdout.write('Application database role is ready.\n');
} finally {
  await admin.end();
}
