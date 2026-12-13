export class AppError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export function errorHandler(error, _req, res, _next) {
  const status = Number.isInteger(error.status) ? error.status : 500;
  const code = error.code ?? 'INTERNAL_ERROR';
  if (status >= 500) {
    res.app.locals.logger.error({ event: 'request.failed', code, error_type: error.name });
  }
  res.status(status).json({ error: { code, message: status >= 500 ? 'An unexpected error occurred' : error.message } });
}

export function notFound(_req, res) {
  res.status(404).json({ error: { code: 'NOT_FOUND', message: 'Route not found' } });
}
