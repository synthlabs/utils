import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
const ps1Path = path.join(root, 'scripts', 'install_deps.ps1');
const ps1Source = readFileSync(ps1Path, 'utf8');

function findPwsh() {
	if (process.platform !== 'win32') return null;
	const result = spawnSync('pwsh', ['-NoProfile', '-Command', '(Get-Process -Id $PID).Path'], {
		encoding: 'utf8'
	});
	if (result.error || result.status !== 0) return null;
	const resolved = result.stdout.trim();
	return resolved && existsSync(resolved) ? resolved : null;
}

const pwshBin = findPwsh();

function hasMsvc() {
	const pf86 = process.env['ProgramFiles(x86)'];
	if (!pf86) return false;
	const vswhere = path.join(pf86, 'Microsoft Visual Studio', 'Installer', 'vswhere.exe');
	if (!existsSync(vswhere)) return false;
	const result = spawnSync(
		vswhere,
		[
			'-latest',
			'-products',
			'*',
			'-requires',
			'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
			'-property',
			'installationPath'
		],
		{ encoding: 'utf8' }
	);
	return !result.error && result.status === 0 && result.stdout.trim().length > 0;
}

function runInstallDepsPs1(t, { tools, ci = true }) {
	const sandbox = mkdtempSync(path.join(tmpdir(), 'utils-install-deps-'));
	t.after(() => rmSync(sandbox, { recursive: true, force: true }));

	const repoDir = path.join(sandbox, 'repo');
	const binDir = path.join(sandbox, 'bin');
	mkdirSync(repoDir, { recursive: true });
	mkdirSync(binDir, { recursive: true });

	writeFileSync(
		path.join(repoDir, 'package.json'),
		JSON.stringify({ packageManager: 'pnpm@12.29.0' })
	);

	writeFileSync(
		path.join(binDir, 'git.cmd'),
		['@echo off', `if "%1"=="rev-parse" echo ${repoDir}`, 'exit /b 0'].join('\r\n') + '\r\n'
	);

	for (const tool of tools) {
		writeFileSync(path.join(binDir, `${tool}.cmd`), '@echo off\r\nexit /b 0\r\n');
	}

	const env = { ...process.env };
	for (const key of Object.keys(env)) {
		if (key.toLowerCase() === 'path') {
			delete env[key];
		}
	}
	const system32 = path.join(process.env.SystemRoot ?? 'C:\\Windows', 'System32');
	env.Path = `${binDir};${system32}`;

	const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps1Path];
	if (ci) args.push('-CI');

	return spawnSync(pwshBin, args, {
		cwd: repoDir,
		encoding: 'utf8',
		env
	});
}

test('install_deps.ps1 treats missing winget as a warning and guards submodule updates', () => {
	assert.doesNotMatch(ps1Source, /Test-Tool\s+'winget'/);
	assert.match(ps1Source, /Write-Warn\s+'winget'/);
	for (const requiredTool of ['cmake', 'MSVC Build Tools', 'rustup', 'Node.js']) {
		assert.match(ps1Source, new RegExp(`Test-Tool\\s+'${requiredTool.replace('.', '\\.')}'`));
	}
	assert.match(ps1Source, /submodule status.*Where-Object\s*\{\s*\$_\s*-match\s*'\^-'\s*\}/);
});

test(
	'install_deps.ps1 -CI succeeds without winget when required tools are present and fails if cmake is missing',
	{ skip: !pwshBin || !hasMsvc() },
	(t) => {
		const okRun = runInstallDepsPs1(t, {
			tools: ['cmake', 'rustup', 'node', 'pnpm'],
			ci: true
		});
		const okOut = `${okRun.stdout}\n${okRun.stderr}`;
		assert.equal(okRun.status, 0, `expected exit 0 without winget:\n${okOut}`);
		assert.match(okOut, /\[WARN\]\s+winget/);
		assert.match(okOut, /all good\./);

		const missRun = runInstallDepsPs1(t, {
			tools: ['rustup', 'node', 'pnpm'],
			ci: true
		});
		const missOut = `${missRun.stdout}\n${missRun.stderr}`;
		assert.equal(missRun.status, 1, `expected exit 1 when cmake is missing:\n${missOut}`);
		assert.match(missOut, /\[WARN\]\s+winget/);
		assert.match(missOut, /1 missing: cmake/);
	}
);
