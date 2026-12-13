import pino from 'pino';
import { config } from './env.js';

export const logger = pino({
  level: config.logLevel,
  base: { service: 'infraopsx-api', environment: config.appEnv },
  redact: {
    paths: ['req.headers.authorization', 'req.headers.cookie', 'password', 'secret', 'databaseUrl'],
    censor: '[REDACTED]',
  },
});
