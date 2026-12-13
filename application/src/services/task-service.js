import { randomUUID } from 'node:crypto';
import { AppError } from '../utils/errors.js';

const statuses = new Set(['todo', 'in_progress', 'done']);
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function validateId(id) {
  if (!uuidPattern.test(id)) throw new AppError(400, 'INVALID_ID', 'Task id must be a UUID');
}

function validateInput(input, { partial = false } = {}) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw new AppError(400, 'INVALID_BODY', 'Request body must be an object');
  const allowed = new Set(['title', 'description', 'status']);
  if (Object.keys(input).some((key) => !allowed.has(key))) throw new AppError(400, 'INVALID_FIELD', 'Request contains an unsupported field');
  const output = {};
  if (!partial || Object.hasOwn(input, 'title')) {
    if (typeof input.title !== 'string' || input.title.trim().length < 1 || input.title.trim().length > 200) {
      throw new AppError(400, 'INVALID_TITLE', 'title must contain 1 to 200 characters');
    }
    output.title = input.title.trim();
  }
  if (!partial || Object.hasOwn(input, 'description')) {
    if (input.description !== undefined && input.description !== null && typeof input.description !== 'string') {
      throw new AppError(400, 'INVALID_DESCRIPTION', 'description must be a string or null');
    }
    if ((input.description ?? '').length > 5000) throw new AppError(400, 'INVALID_DESCRIPTION', 'description must be at most 5000 characters');
    output.description = input.description ?? '';
  }
  if (!partial || Object.hasOwn(input, 'status')) {
    const status = partial ? input.status : (input.status ?? 'todo');
    if (typeof status !== 'string' || !statuses.has(status)) throw new AppError(400, 'INVALID_STATUS', 'status must be todo, in_progress, or done');
    output.status = status;
  }
  if (partial && Object.keys(output).length === 0) throw new AppError(400, 'EMPTY_UPDATE', 'At least one task field must be provided');
  return output;
}

export function createTaskService(db) {
  return {
    async list() {
      const { rows } = await db.query('SELECT id, title, description, status, created_at, updated_at FROM tasks ORDER BY created_at DESC');
      return rows;
    },
    async get(id) {
      validateId(id);
      const { rows } = await db.query('SELECT id, title, description, status, created_at, updated_at FROM tasks WHERE id = $1', [id]);
      if (!rows[0]) throw new AppError(404, 'TASK_NOT_FOUND', 'Task not found');
      return rows[0];
    },
    async create(input) {
      const task = validateInput(input);
      const id = randomUUID();
      const { rows } = await db.query(
        'INSERT INTO tasks (id, title, description, status) VALUES ($1, $2, $3, $4) RETURNING id, title, description, status, created_at, updated_at',
        [id, task.title, task.description, task.status],
      );
      return rows[0];
    },
    async update(id, input) {
      validateId(id);
      const task = validateInput(input, { partial: true });
      const { rows } = await db.query(
        'UPDATE tasks SET title = COALESCE($2, title), description = COALESCE($3, description), status = COALESCE($4, status), updated_at = NOW() WHERE id = $1 RETURNING id, title, description, status, created_at, updated_at',
        [id, task.title ?? null, task.description ?? null, task.status ?? null],
      );
      if (!rows[0]) throw new AppError(404, 'TASK_NOT_FOUND', 'Task not found');
      return rows[0];
    },
    async remove(id) {
      validateId(id);
      const { rowCount } = await db.query('DELETE FROM tasks WHERE id = $1', [id]);
      if (!rowCount) throw new AppError(404, 'TASK_NOT_FOUND', 'Task not found');
    },
  };
}
