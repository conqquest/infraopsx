import { createServer } from 'node:http';
import { createApp } from './app.js';
import { pool } from './config/database.js';
import { config } from './config/env.js';
import { logger } from './config/logger.js';

const app = createApp({ db: pool });
const server = createServer(app);
server.listen(config.port, '0.0.0.0', () => {
  logger.info({ event: 'server.started', port: config.port, version: config.appVersion });
});

let shuttingDown = false;
async function shutdown(signal) {
  if (shuttingDown) return;
  shuttingDown = true;
  logger.info({ event: 'server.shutdown_started', signal });
  const forceExit = setTimeout(() => { logger.error({ event: 'server.shutdown_timeout' }); process.exit(1); }, 10_000);
  forceExit.unref();
  server.close(async (error) => {
    try {
      await pool.end();
      clearTimeout(forceExit);
      if (error) { logger.error({ event: 'server.shutdown_failed', error_type: error.name }); process.exitCode = 1; }
      else logger.info({ event: 'server.stopped' });
    } catch (poolError) {
      logger.error({ event: 'server.database_shutdown_failed', error_type: poolError.name });
      process.exitCode = 1;
    }
  });
  server.closeIdleConnections?.();
}

process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
