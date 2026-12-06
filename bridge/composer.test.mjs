import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'shannon-composer-'));
process.env.SHANNON_UPLOADS_DIR = path.join(tmp, 'uploads');
const c = await import('./composer.mjs');

test('front matter: plain, quoted and folded values', () => {
  const fm = c.frontMatter('---\nname: build\ndescription: >-\n  Build a feature\n  end to end\nuser-invocable: false\n---\nbody');
  assert.equal(fm.name, 'build');
  assert.equal(fm.description, 'Build a feature end to end');
  assert.equal(fm['user-invocable'], 'false');
  assert.equal(c.frontMatter('---\ndescription: "Say \\"hi\\""\n---').description, 'Say "hi"');
  assert.deepEqual(c.frontMatter('no front matter'), {});
});

test('project skills and commands, hidden skills left out', () => {
  const proj = path.join(tmp, 'proj');
  fs.mkdirSync(path.join(proj, '.claude', 'skills', 'deploy'), { recursive: true });
  fs.writeFileSync(path.join(proj, '.claude', 'skills', 'deploy', 'SKILL.md'), '---\nname: deploy\ndescription: Ship it\n---\n');
  fs.mkdirSync(path.join(proj, '.claude', 'skills', 'internal'), { recursive: true });
  fs.writeFileSync(path.join(proj, '.claude', 'skills', 'internal', 'SKILL.md'), '---\nname: internal\nuser-invocable: false\n---\n');
  fs.mkdirSync(path.join(proj, '.claude', 'commands', 'git'), { recursive: true });
  fs.writeFileSync(path.join(proj, '.claude', 'commands', 'git', 'sync.md'), 'Pull and push\n');
  const names = c.listCommands(proj);
  const deploy = names.find((x) => x.name === 'deploy');
  assert.equal(deploy.description, 'Ship it');
  assert.equal(deploy.source, 'Project');
  assert.equal(names.find((x) => x.name === 'git:sync').description, 'Pull and push');
  assert.ok(!names.some((x) => x.name === 'internal'));
  assert.ok(names.some((x) => x.name === 'compact'));
});

test('files outside git: folders listed, heavy folders skipped', () => {
  const proj = path.join(tmp, 'plain');
  fs.mkdirSync(path.join(proj, 'src', 'ui'), { recursive: true });
  fs.mkdirSync(path.join(proj, 'node_modules', 'x'), { recursive: true });
  fs.writeFileSync(path.join(proj, 'src', 'ui', 'a.ts'), '');
  fs.writeFileSync(path.join(proj, 'node_modules', 'x', 'b.js'), '');
  const { files } = c.listFiles(proj);
  assert.ok(files.includes('src/ui/a.ts'));
  assert.ok(files.includes('src/') && files.includes('src/ui/'));
  assert.ok(!files.some((f) => f.startsWith('node_modules')));
  assert.deepEqual(c.listFiles('relative/path').files, []);
});

test('safe names have no spaces, path parts or leading @', () => {
  assert.equal(c.safeName('My Photo (1).JPG'), 'My-Photo-1.jpg');
  assert.equal(c.safeName('../../etc/passwd'), 'passwd');
  assert.equal(c.safeName('@notes.md'), 'notes.md');
  assert.equal(c.safeName(''), 'file');
});

test('uploads stay inside the uploads folder', () => {
  const saved = c.saveUpload('shot.png', Buffer.from('png'));
  assert.ok(saved.path.startsWith(process.env.SHANNON_UPLOADS_DIR));
  assert.equal(c.uploadPath(saved.path), fs.realpathSync(saved.path));
  const outside = path.join(tmp, 'outside.txt');
  fs.writeFileSync(outside, 'x');
  assert.equal(c.uploadPath(outside), null);
  assert.equal(c.uploadPath(path.join(process.env.SHANNON_UPLOADS_DIR, '..', 'outside.txt')), null);
  assert.equal(c.deleteUpload(outside), false);
  assert.ok(fs.existsSync(outside));
  assert.equal(c.deleteUpload(saved.path), true);
  assert.ok(!fs.existsSync(saved.path));
});

test('old upload days are pruned', () => {
  const old = path.join(process.env.SHANNON_UPLOADS_DIR, '2000-01-01');
  fs.mkdirSync(old, { recursive: true });
  fs.writeFileSync(path.join(old, 'x'), '');
  assert.equal(c.pruneUploads(), 1);
  assert.ok(!fs.existsSync(old));
});
