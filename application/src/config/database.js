import pg from 'pg';
import { config } from './env.js';

const { Pool } = pg;
export const pool = new Pool({
  ...config.database,
  max: config.dbPoolMax,
  idleTimeoutMillis: 30_000,
  connectionTimeoutMillis: 5_000,
  application_name: 'infraopsx-api',
  ssl: config.nodeEnv === 'production' ? { rejectUnauthorized: true } : undefined,
});
pool.on('error', (error) => {
  console.error(JSON.stringify({ level: 'error', event: 'db.idle_client_error', error_type: error.name, code: error.code }));
});
