import 'dotenv/config';
import { z } from 'zod';

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  APP_ENV: z.string().min(1).default('local'),
  PORT: z.coerce.number().int().min(1).max(65535).default(3000),
  DB_HOST: z.string().min(1).default('localhost'),
  DB_PORT: z.coerce.number().int().min(1).max(65535).default(5432),
  DB_NAME: z.string().min(1).default('infraopsx'),
  DB_USER: z.string().min(1).default('infraopsx'),
  DB_PASSWORD: z.string().min(1),
  DB_POOL_MAX: z.coerce.number().int().min(1).max(50).default(10),
  LOG_LEVEL: z.enum(['fatal', 'error', 'warn', 'info', 'debug', 'trace', 'silent']).default('info'),
  APP_VERSION: z.string().default('local'),
});

const result = schema.safeParse(process.env);
if (!result.success) {
  // Report field names only. Configuration values can contain secrets.
  throw new Error(`Invalid application configuration: ${result.error.issues.map((issue) => issue.path.join('.')).join(', ')}`);
}

export const config = Object.freeze({
  nodeEnv: result.data.NODE_ENV,
  appEnv: result.data.APP_ENV,
  port: result.data.PORT,
  database: {
    host: result.data.DB_HOST,
    port: result.data.DB_PORT,
    database: result.data.DB_NAME,
    user: result.data.DB_USER,
    password: result.data.DB_PASSWORD,
  },
  dbPoolMax: result.data.DB_POOL_MAX,
  logLevel: result.data.LOG_LEVEL,
  appVersion: result.data.APP_VERSION,
});
