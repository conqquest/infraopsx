import { readdir, readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import pg from 'pg';
import { config } from '../src/config/env.js';

const { Pool } = pg;
const pool = new Pool({
  ...config.database,
  max: 1,
  connectionTimeoutMillis: 5000,
  ssl: config.nodeEnv === 'production' ? { rejectUnauthorized: true } : undefined,
});
const migrationDir = fileURLToPath(new URL('../migrations/', import.meta.url));

try {
  const client = await pool.connect();
  try {
    await client.query('SELECT pg_advisory_lock(781245190)');
    await client.query('CREATE TABLE IF NOT EXISTS schema_migrations (name TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW())');
    const files = (await readdir(migrationDir)).filter((file) => file.endsWith('.sql')).sort();
    for (const name of files) {
      const applied = await client.query('SELECT 1 FROM schema_migrations WHERE name = $1', [name]);
      if (applied.rowCount) continue;
      const sql = await readFile(path.join(migrationDir, name), 'utf8');
      await client.query('BEGIN');
      try {
        await client.query(sql);
        await client.query('INSERT INTO schema_migrations (name) VALUES ($1)', [name]);
        await client.query('COMMIT');
        process.stdout.write(`Applied ${name}\n`);
      } catch (error) {
        await client.query('ROLLBACK');
        throw error;
      }
    }
    await client.query('SELECT pg_advisory_unlock(781245190)');
  } finally {
    client.release();
  }
} catch (error) {
  process.stderr.write(`Migration failed: ${error.message}\n`);
  process.exitCode = 1;
} finally {
  await pool.end();
}
