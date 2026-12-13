import { Router } from 'express';
import { createTaskController } from '../controllers/task-controller.js';
import { createTaskService } from '../services/task-service.js';

export function taskRoutes(db) {
  const router = Router();
  const controller = createTaskController(createTaskService(db));
  router.get('/', controller.list);
  router.get('/:id', controller.get);
  router.post('/', controller.create);
  router.put('/:id', controller.update);
  router.delete('/:id', controller.remove);
  return router;
}
