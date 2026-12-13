import pg from 'pg';
import pino from 'pino';
import request from 'supertest';
import { afterAll, beforeAll, describe, expect, test } from '@jest/globals';
import { createApp } from '../../src/app.js';

const safeTestDatabase = process.env.TEST_DB_NAME && /_test$/i.test(process.env.TEST_DB_NAME);
const integration = safeTestDatabase ? describe : describe.skip;

integration('PostgreSQL-backed task API (isolated *_test database only)', () => {
  const { Pool } = pg;
  let db;
  let app;
  const createdIds = [];

  beforeAll(async () => {
    db = new Pool({ host: process.env.TEST_DB_HOST, port: Number(process.env.TEST_DB_PORT ?? 5432), database: process.env.TEST_DB_NAME, user: process.env.TEST_DB_USER, password: process.env.TEST_DB_PASSWORD, max: 2, connectionTimeoutMillis: 3000 });
    await db.query(`CREATE TABLE IF NOT EXISTS tasks (
      id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
      title VARCHAR(200) NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      status VARCHAR(20) NOT NULL DEFAULT 'todo' CHECK (status IN ('todo', 'in_progress', 'done')),
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )`);
    app = createApp({ db, settings: { appEnv: 'integration-test', appVersion: 'test' }, log: pino({ enabled: false }) });
  });

  afterAll(async () => {
    if (createdIds.length) await db.query('DELETE FROM tasks WHERE id = ANY($1::uuid[])', [createdIds]);
    await db.end();
  });

  test('creates, reads, updates, lists and deletes through HTTP and PostgreSQL', async () => {
    const created = await request(app).post('/api/tasks').send({ title: 'Integration task', description: 'temporary' });
    expect(created.status).toBe(201);
    createdIds.push(created.body.data.id);
    const taskId = created.body.data.id;
    expect((await request(app).get(`/api/tasks/${taskId}`)).body.data.title).toBe('Integration task');
    expect((await request(app).get('/api/tasks')).body.data.some((task) => task.id === taskId)).toBe(true);
    expect((await request(app).put(`/api/tasks/${taskId}`).send({ status: 'done' })).body.data.status).toBe('done');
    expect((await request(app).delete(`/api/tasks/${taskId}`)).status).toBe(204);
    createdIds.pop();
  });
});
