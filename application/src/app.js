import express from 'express';
import helmet from 'helmet';
import pinoHttp from 'pino-http';
import { config } from './config/env.js';
import { logger } from './config/logger.js';
import { taskRoutes } from './routes/task-routes.js';
import { errorHandler, notFound } from './utils/errors.js';

export function createApp({ db, log = logger, settings = config }) {
  const app = express();
  app.disable('x-powered-by');
  app.locals.logger = log;
  const httpDemo = ['dev', 'local', 'local-compose'].includes(settings.appEnv);
  app.use(helmet(httpDemo ? {
    contentSecurityPolicy: { directives: { 'upgrade-insecure-requests': null } },
    strictTransportSecurity: false,
  } : {}));
  app.use(express.json({ limit: '32kb', strict: true }));
  app.use(pinoHttp({ logger: log, autoLogging: { ignore: (req) => req.url === '/health' } }));
  app.get('/health', (_req, res) => res.json({ status: 'ok' }));
  app.get('/ready', async (_req, res) => {
    try {
      await db.query('SELECT 1');
      res.json({ status: 'ready', database: 'available' });
    } catch {
      res.status(503).json({ status: 'not_ready', database: 'unavailable' });
    }
  });
  app.get('/version', (_req, res) => res.json({ name: 'infraopsx-api', version: settings.appVersion, environment: settings.appEnv }));
  app.use('/api/tasks', taskRoutes(db));
  app.use(express.static(new URL('./dashboard/', import.meta.url).pathname, { index: 'index.html' }));
  app.use(notFound);
  app.use(errorHandler);
  return app;
}
