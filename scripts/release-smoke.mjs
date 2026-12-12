#!/usr/bin/env node
// 在无 Node 的 PATH、空 HOME 与隔离数据中验证已打包的命令，不接触用户安装。
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { cleanupSmoke, assertNoSecrets } from './release-smoke-cleanup.mjs';
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdtempSync, mkdirSync, readFileSync, symlinkSync, unlinkSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';

const sourceApp = resolve(process.argv[2] ?? '.devpanel-dev/codex/v04/release/DevPanel.app');
const home = mkdtempSync(join(tmpdir(), 'dp-pkg-'));
const app = join(home, '独立目录 with space/DevPanel.app');
cpSync(sourceApp, app, { recursive: true, verbatimSymlinks: true });
for (const name of ['LICENSE', 'THIRD_PARTY_NOTICES.md']) {
  assert(existsSync(join(app, 'Contents/Resources', name)), `发布包缺少 ${name}`);
}
const runtime = join(app, 'Contents/Resources/runtime');
const node = join(runtime, 'node/bin/node');
const chosenBin = join(home, 'chosen bin');
mkdirSync(chosenBin);
for (const name of ['devpanel', 'devpaneld']) symlinkSync(join(runtime, 'bin', name), join(chosenBin, name));
const cli = join(chosenBin, 'devpanel');
const metadata = JSON.parse(readFileSync(join(runtime, 'runtime.json'), 'utf8'));
assert.match(metadata.source?.commit ?? '', /^[a-f0-9]{40}$/);
assert.match(metadata.source?.sha256 ?? '', /^[a-f0-9]{64}$/);
for (const name of ['quickstart.md', 'quickstart.zh-CN.md', 'skills/devpanel/SKILL.md', 'demo/create-config.mjs', 'action-parameters/create-config.mjs', 'action-parameters.zh-CN.md', 'source-files.json']) {
  assert(existsSync(join(app, 'Contents/Resources', name)), `发布包缺少 ${name}`);
}
const env = { PATH: '/usr/bin:/bin', HOME: home, DEVPANEL_HOME: join(home, 'data'), DEVPANEL_PORT: '0', LANG: 'en_US.UTF-8' };
mkdirSync(join(home, 'project'));
const secret = 'v04-release-secret-589164';
writeFileSync(join(home, 'config.json'), JSON.stringify({ schemaVersion: 1, name: '发布包验收', root: join(home, 'project'),
  env: { TOKEN: { secret: true, value: secret } },
  params: [{ key: 'password', label: '密码', type: 'string', secret: true, value: secret }],
  services: [{ id: 'server', name: '服务', cwd: '.', command: [node, '-e', 'console.log("ready", process.env.TOKEN, process.argv[1]); console.log("x".repeat(100)); setInterval(()=>{},1000)', '${password}'], stopTimeoutSec: 2 },
    { id: 'aux', name: '独立服务', cwd: '.', followProject: false, command: [node, '-e', 'setInterval(()=>{},1000)'], stopTimeoutSec: 2 }],
  actions: [{ id: 'deploy', name: '示例打包部署', cwd: '.', runLabel: '开始部署',
    command: [node, '-e', 'console.log(JSON.stringify({services:JSON.parse(process.argv[1]),backup:process.env.BACKUP_DATABASE}));console.log(process.argv[2])', '${action.services}', '${action.token}'],
    env: { BACKUP_DATABASE: '${action.backup}' }, params: [
      { key: 'services', label: '部署服务', type: 'multiselect', required: true, default: ['frontend', 'backend'], choices: [{ value: 'frontend', label: '前端' }, { value: 'backend', label: '后端' }, { value: 'runtime', label: 'Runtime' }] },
      { key: 'backup', label: '备份数据库', type: 'boolean', default: true },
      { key: 'token', label: '密钥', type: 'string', secret: true, default: secret },
    ] }],
}));
const outputs = [];
let identities = [];
function processRows() {
  const result = spawnSync('/bin/ps', ['-axo', 'pid,ppid,lstart,command'], { env, encoding: 'utf8' });
  assert.equal(result.status, 0);
  return result.stdout.split('\n').map(line => {
    const match = line.match(/^\s*(\d+)\s+(\d+)\s+(.{24})\s+(.*)$/);
    return match ? { pid: Number(match[1]), ppid: Number(match[2]), startedAt: match[3], command: match[4] } : null;
  }).filter(Boolean);
}
const commandHash = text => createHash('sha256').update(text).digest('hex');
function remember(daemonPid) {
  const rows = processRows();
  const owned = new Map(identities.map(identity => [identity.pid, identity]));
  if (daemonPid) {
    const row = rows.find(row => row.pid === daemonPid);
    if (row) owned.set(row.pid, { pid: row.pid, ppid: row.ppid, startedAt: row.startedAt, commandHash: commandHash(row.command) });
  }
  for (let changed = true; changed;) {
    changed = false;
    for (const row of rows) {
      const parent = rows.find(parent => parent.pid === row.ppid);
      if (owned.has(row.pid) || !parent || owned.get(parent.pid)?.startedAt !== parent.startedAt) continue;
      owned.set(row.pid, { pid: row.pid, ppid: row.ppid, startedAt: row.startedAt, commandHash: commandHash(row.command) });
      changed = true;
    }
  }
  identities = [...owned.values()];
}
function command(args) {
  const result = spawnSync(cli, [...args, '--json'], { env, encoding: 'utf8', timeout: 30000 });
  assertNoSecrets({ stdout: result.stdout, stderr: result.stderr }, [secret]);
  outputs.push({ args, status: result.status, stdout: result.stdout, stderr: result.stderr });
  remember();
  assert.equal(result.error, undefined);
  assert.equal(result.status, 0, `${args.join(' ')}: ${result.stdout} ${result.stderr}`);
  return args[0] === 'logs' && !args.includes('--digest') && !args.includes('--search')
    ? result.stdout.trim().split('\n').filter(Boolean).map(line => JSON.parse(line)) : JSON.parse(result.stdout);
}
let project, started = false;
let failure;
try {
  const daemon = command(['daemon', 'start']);
  started = true;
  remember(daemon.pid);
  assert.equal(daemon.version, metadata.version, 'daemon 返回版本必须与发布包一致');
  assert(daemon.capabilities.includes('action-params-v1'));
  assert(daemon.capabilities.includes('project-scope-v1'));
  const discovery = JSON.parse(readFileSync(join(env.DEVPANEL_HOME, 'daemon.json'), 'utf8'));
  assert.equal(discovery.version, metadata.version, '发现文件版本必须与发布包一致');
  project = command(['project', 'register', '--config', join(home, 'config.json')]).project.id;
  const auxiliary = command(['start', project, '--service', 'aux']).results[0].runId;
  assert(auxiliary);
  const operation = command(['start', project]);
  assert.deepEqual(operation.serviceIds, ['server']);
  remember();
  const run = operation.results[0].runId;
  assert.equal(operation.state, 'succeeded');
  let page = [];
  for (let i = 0; i < 40; i++) {
    page = command(['logs', project, '--run', run]);
    if (page.some(line => line.stream === 'out' && line.text.includes('ready'))) break;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  assert(page.some(line => line.stream === 'out' && line.text.includes('ready') && line.text.includes('[REDACTED]')),
    '必须读取业务 stdout，并确认敏感环境变量与选项已遮盖');
  const search = command(['logs', project, '--run', run, '--search', 'ready', '--context', '1']);
  assert(search.matches.length > 0);
  assert(JSON.stringify(search).includes('[REDACTED]'));
  command(['status', project]);
  const actionConfig = command(['project', 'show', project]);
  const deployed = command(['action', 'run', project, 'deploy', '--params', '{"services":["backend","runtime"],"backup":false}', '--if-revision', '1']);
  assert.equal(deployed.state, 'succeeded');
  assert.deepEqual(deployed.actionParams.map(p => p.value), [['backend', 'runtime'], false, { secret: true }]);
  assert.deepEqual(deployed.actionParams[0].choices.map(c => c.label), ['后端', 'Runtime']);
  const actionLogs = command(['logs', project, '--run', deployed.id]);
  assert(actionLogs.some(line => line.text.includes('"backup":"false"')));
  assert(actionLogs.some(line => line.text.includes('[REDACTED]')));
  const defaults = command(['action', 'run', project, 'deploy']);
  assert.deepEqual(defaults.actionParams.slice(0, 2).map(p => p.value), [['frontend', 'backend'], true]);
  assert.deepEqual(command(['project', 'show', project]), actionConfig);
  for (const action of ['restart', 'stop']) {
    const op = command([action, project, '--agent', 'codex']);
    assert.equal(op.state, 'succeeded');
    assert.deepEqual(op.serviceIds, ['server']);
    assert.equal(command(['status', project]).services.find(s => s.id === 'aux').currentRun.id, auxiliary);
  }
  command(['stop', project, '--service', 'aux']);
  command(['project', 'remove', project]);
  project = undefined;
  const demoRoot = join(home, 'demo 中文');
  const create = spawnSync(node, [join(app, 'Contents/Resources/demo/create-config.mjs'), demoRoot], { env, encoding: 'utf8', timeout: 10000 });
  assert.equal(create.status, 0, create.stderr);
  const demoConfig = join(demoRoot, 'devpanel-demo.json');
  assert(command(['project', 'validate', '--config', demoConfig]).ok);
  const registration = command(['project', 'register', '--config', demoConfig]);
  project = registration.project.id;
  const portableFile = join(home, 'devpanel.json');
  command(['project', 'export', project, '--file', portableFile]);
  const portable = JSON.parse(readFileSync(portableFile, 'utf8'));
  assert(!JSON.stringify(portable).includes(runtime));
  const copyRoot = join(home, 'demo feature');
  cpSync(demoRoot, copyRoot, { recursive: true });
  const inputFile = join(home, 'devpanel.local.inputs.json');
  writeFileSync(inputFile, JSON.stringify(Object.fromEntries(portable.inputs.map(input => [input.id, node]))), { mode: 0o600 });
  const importArgs = ['project', 'import', '--config', portableFile, '--root', copyRoot, '--inputs', inputFile, '--group', 'demo', '--instance', 'feature'];
  const preview = command(importArgs);
  assert.equal(preview.applied, false); assert.equal(preview.validation.ok, true);
  assert.equal(command(['project', 'list']).length, 1);
  const imported = command([...importArgs, '--apply']);
  assert.notEqual(imported.projectId, project);
  const importedView = command(['status', imported.projectId]);
  assert.equal(importedView.services[0].state, 'idle');
  assert.deepEqual(importedView.instance, { group: 'demo', name: 'feature' });
  command(['project', 'remove', imported.projectId]);
  const report = command(['start', project, '--wait-ready', '--agent', 'codex', '--task', 'package-smoke', '--task-label', '发布包验证']);
  assert.equal(report.services[0].ready.state, 'ready');
  const digest = command(['logs', project, '--service', 'web', '--digest']);
  assert(digest.runId);
  const activity = command(['activity', project, '--task', 'package-smoke']);
  assert(activity.entries.some(entry => entry.actor.taskId === 'package-smoke' && entry.actor.taskLabel === '发布包验证'));
  command(['stop', project]);
  command(['project', 'remove', project]);
  project = undefined;
} catch (error) { failure = error; }
finally {
  let remaining = [];
  try {
    await cleanupSmoke({
      stopProject: () => { if (started && project) command(['stop', project]); },
      stopDaemon: () => { if (started) command(['daemon', 'stop', '--stop-services']); },
      audit: async () => {
        for (let i = 0; i < 100; i++) {
          remember();
          remaining = processRows().filter(row => identities.some(old => old.pid === row.pid && old.startedAt === row.startedAt));
          if (!remaining.length) break;
          await new Promise(resolve => setTimeout(resolve, 50));
        }
        const leaked = remaining.map(({ pid, ppid, startedAt }) => ({ pid, ppid, startedAt }));
        // Failure cleanup still verifies every saved PID, start time and command before signaling.
        for (const signal of ['SIGTERM', 'SIGKILL']) {
          const rows = processRows();
          for (const old of [...identities].reverse()) {
            const row = rows.find(row => row.pid === old.pid && row.startedAt === old.startedAt && commandHash(row.command) === old.commandHash);
            if (row) { try { process.kill(row.pid, signal); } catch (error) { if (error.code !== 'ESRCH') throw error; } }
          }
          await new Promise(resolve => setTimeout(resolve, 100));
        }
        remaining = processRows().filter(row => identities.some(old => old.pid === row.pid && old.startedAt === row.startedAt))
          .map(({ pid, ppid, startedAt }) => ({ pid, ppid, startedAt }));
        assert.deepEqual(remaining, [], '本轮发布包进程必须全部退出');
        assert.deepEqual(leaked, [], '正常关闭后不得遗留已核验进程');
        assert(!existsSync(join(env.DEVPANEL_HOME, 'daemon.json')));
      },
    });
  } catch (error) { failure = failure ? new AggregateError([failure, error], '发布包验证与清理失败') : error; }
  const report = { app, home, env, outputs, identities, remaining, failure: failure?.message };
  assertNoSecrets(report, [secret]);
  writeFileSync(join(home, 'result.json'), JSON.stringify(report, null, 2));
  if (failure) throw failure;
  // Uninstall only links created in this test, after all processes are stopped.
  for (const name of ['devpanel', 'devpaneld']) unlinkSync(join(chosenBin, name));
  assert(!existsSync(cli));
  console.log(`发布包无外部 Node 验证通过：${home}/result.json`);
}
