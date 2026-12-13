import request from 'supertest';
import pino from 'pino';
import { describe, expect, jest, test } from '@jest/globals';
import { createApp } from '../../src/app.js';
import { errorHandler } from '../../src/utils/errors.js';

const id = 'b2db1817-8dd7-4be0-8d18-7448248ccb59';
const row = { id, title: 'Provision dev VPC', description: '', status: 'todo', created_at: '2026-12-13T00:00:00Z', updated_at: '2026-12-13T00:00:00Z' };

function makeApp() {
  const db = { query: jest.fn() };
  const app = createApp({ db, log: pino({ enabled: false }), settings: { appEnv: 'test', appVersion: 'test' } });
  return { app, db };
}

describe('operational endpoints', () => {
  test('does not log exception messages that may contain connection details', () => {
    const logger = { error: jest.fn() };
    const response = { app: { locals: { logger } }, status: jest.fn().mockReturnThis(), json: jest.fn() };
    errorHandler(new Error('password=do-not-log'), {}, response, () => {});
    expect(logger.error).toHaveBeenCalledWith({ event: 'request.failed', code: 'INTERNAL_ERROR', error_type: 'Error' });
    expect(JSON.stringify(logger.error.mock.calls)).not.toContain('do-not-log');
  });

  test('reports liveness without a database query', async () => {
    const { app, db } = makeApp();
    const response = await request(app).get('/health');
    expect(response.status).toBe(200);
    expect(response.body).toEqual({ status: 'ok' });
    expect(db.query).not.toHaveBeenCalled();
  });

  test('reports database readiness', async () => {
    const { app, db } = makeApp();
    db.query.mockResolvedValue({ rows: [{ '?column?': 1 }] });
    const response = await request(app).get('/ready');
    expect(response.status).toBe(200);
    expect(response.body.status).toBe('ready');
  });

  test('returns unavailable without disclosing connection details', async () => {
    const { app, db } = makeApp();
    db.query.mockRejectedValue(new Error('password=do-not-leak'));
    const response = await request(app).get('/ready');
    expect(response.status).toBe(503);
    expect(JSON.stringify(response.body)).not.toContain('do-not-leak');
  });

  test('reports version and deployment environment', async () => {
    const { app } = makeApp();
    const response = await request(app).get('/version');
    expect(response.body).toEqual({ name: 'infraopsx-api', version: 'test', environment: 'test' });
  });
});

describe('task API', () => {
  test('lists tasks', async () => {
    const { app, db } = makeApp();
    db.query.mockResolvedValue({ rows: [row] });
    const response = await request(app).get('/api/tasks');
    expect(response.status).toBe(200);
    expect(response.body.data).toEqual([row]);
  });

  test('gets a task using a parameterized UUID', async () => {
    const { app, db } = makeApp();
    db.query.mockResolvedValue({ rows: [row] });
    const response = await request(app).get(`/api/tasks/${id}`);
    expect(response.status).toBe(200);
    expect(db.query.mock.calls[0][0]).toContain('WHERE id = $1');
    expect(db.query.mock.calls[0][1]).toEqual([id]);
  });

  test('creates a task and applies defaults', async () => {
    const { app, db } = makeApp();
    db.query.mockResolvedValue({ rows: [row] });
    const response = await request(app).post('/api/tasks').send({ title: ' Provision dev VPC ' });
    expect(response.status).toBe(201);
    expect(db.query.mock.calls[0][1][1]).toBe('Provision dev VPC');
    expect(db.query.mock.calls[0][1][3]).toBe('todo');
  });

  test('rejects invalid task data', async () => {
    const { app, db } = makeApp();
    const response = await request(app).post('/api/tasks').send({ title: '', status: 'unknown' });
    expect(response.status).toBe(400);
    expect(db.query).not.toHaveBeenCalled();
  });

  test('rejects null status on task update', async () => {
    const { app, db } = makeApp();
    const response = await request(app).put(`/api/tasks/${id}`).send({ status: null });
    expect(response.status).toBe(400);
    expect(db.query).not.toHaveBeenCalled();
  });

  test('updates a task', async () => {
    const { app, db } = makeApp();
    db.query.mockResolvedValue({ rows: [{ ...row, status: 'done' }] });
    const response = await request(app).put(`/api/tasks/${id}`).send({ status: 'done' });
    expect(response.status).toBe(200);
    expect(db.query.mock.calls[0][1]).toEqual([id, null, null, 'done']);
  });

  test('deletes a task', async () => {
    const { app, db } = makeApp();
    db.query.mockResolvedValue({ rowCount: 1 });
    const response = await request(app).delete(`/api/tasks/${id}`);
    expect(response.status).toBe(204);
  });

  test('returns 404 for a missing task and invalid ids are rejected', async () => {
    const { app, db } = makeApp();
    db.query.mockResolvedValue({ rows: [] });
    expect((await request(app).get(`/api/tasks/${id}`)).status).toBe(404);
    expect((await request(app).get('/api/tasks/not-a-uuid')).status).toBe(400);
  });
});
