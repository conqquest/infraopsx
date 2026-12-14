const el = (id) => document.getElementById(id);
const states = ['todo', 'in_progress', 'done'];
let busy = false;
async function request(path, options = {}) {
  const response = await fetch(path, { cache: 'no-store', signal: AbortSignal.timeout(8000), ...options });
  if (response.status === 204) return null;
  const body = await response.json();
  if (!response.ok) throw new Error(body?.error?.message || `HTTP ${response.status}`);
  return body;
}
function status(id, text, good) { const node = el(id); node.textContent = text; node.className = good ? 'good' : 'bad'; }
function message(text, good = true) { status('message', text, good); }
function renderTasks(tasks) {
  const list = el('task-list'); list.replaceChildren();
  if (!tasks.length) { list.textContent = 'No tasks yet. Add a sample task to demonstrate database writes.'; return; }
  for (const task of tasks) {
    const row = document.createElement('div'); row.className = 'task';
    const title = document.createElement('strong'); title.textContent = task.title;
    const select = document.createElement('select'); select.setAttribute('aria-label', `Status for ${task.title}`);
    for (const state of states) { const option = document.createElement('option'); option.value = state; option.textContent = state.replace('_', ' '); select.append(option); }
    select.value = task.status;
    select.addEventListener('change', async () => { select.disabled = true; try { await request(`/api/tasks/${encodeURIComponent(task.id)}`, { method: 'PUT', headers: {'Content-Type':'application/json'}, body: JSON.stringify({status:select.value}) }); message('Task updated.'); } catch (error) { message(error.message, false); } finally { await refresh(); select.disabled = false; } });
    const remove = document.createElement('button'); remove.type = 'button'; remove.textContent = 'Delete';
    remove.addEventListener('click', async () => { if (!window.confirm('Delete this sample task?')) return; remove.disabled = true; try { await request(`/api/tasks/${encodeURIComponent(task.id)}`, {method:'DELETE'}); message('Task deleted.'); } catch (error) { message(error.message, false); } finally { await refresh(); remove.disabled = false; } });
    row.append(title, select, remove); list.append(row);
  }
}
async function refresh() {
  if (busy) return; busy = true; el('refresh').disabled = true;
  try {
    const [health, ready, version, tasks] = await Promise.allSettled(['/health','/ready','/version','/api/tasks'].map(path => request(path)));
    const healthy = health.status === 'fulfilled' && health.value.status === 'ok';
    const database = ready.status === 'fulfilled' && ready.value.database === 'available';
    const versionOK = version.status === 'fulfilled';
    const tasksOK = tasks.status === 'fulfilled' && Array.isArray(tasks.value.data);
    status('health', healthy ? 'Healthy' : 'Unavailable', healthy);
    status('database', database ? 'Available' : 'Unavailable', database);
    status('overall', healthy && database && versionOK && tasksOK ? '● All application checks passed' : '● One or more checks failed', healthy && database && versionOK && tasksOK);
    el('environment').textContent = versionOK ? version.value.environment : 'Unknown';
    el('version').textContent = versionOK ? version.value.version : 'Version unavailable';
    el('count').textContent = tasksOK ? String(tasks.value.data.length) : '—';
    if (tasksOK) renderTasks(tasks.value.data); else el('task-list').textContent = 'Unable to retrieve tasks.';
    el('updated').textContent = `Last checked ${new Date().toLocaleTimeString()}`;
  } finally { busy = false; el('refresh').disabled = false; }
}
el('refresh').addEventListener('click', refresh);
el('task-form').addEventListener('submit', async (event) => {
  event.preventDefault(); const input = el('task-title'); const submit = event.currentTarget.querySelector('button'); submit.disabled = true;
  try { await request('/api/tasks', {method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({title:input.value.trim()})}); input.value = ''; message('Task created in the database.'); } catch(error) { message(error.message, false); } finally { await refresh(); submit.disabled = false; }
});
refresh();
