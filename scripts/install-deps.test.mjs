import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
	existsSync,
	mkdirSync,
	mkdtempSync,
	readFileSync,
	rmSync,
	symlinkSync,
	writeFileSync
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
const ps1Path = path.join(root, 'scripts', 'install_deps.ps1');
const ps1Source = readFileSync(ps1Path, 'utf8');
const shPath = path.join(root, 'scripts', 'install_deps.sh');
const pnpmVersion = '12.29.0';
const isWindows = process.platform === 'win32';

function findPwsh() {
	if (!isWindows) return null;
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

function runInstallDeps(
	t,
	{ cmake = true, ci = true, pnpm = pnpmVersion, pin = pnpmVersion, installExit = 0 } = {}
) {
	const sandbox = mkdtempSync(path.join(tmpdir(), 'utils-install-deps-'));
	t.after(() => rmSync(sandbox, { recursive: true, force: true }));

	const repoDir = path.join(sandbox, 'repo');
	const binDir = path.join(sandbox, 'bin');
	mkdirSync(repoDir, { recursive: true });
	mkdirSync(binDir, { recursive: true });

	writeFileSync(
		path.join(repoDir, 'package.json'),
		JSON.stringify({ packageManager: `pnpm@${pin}` })
	);

	const npmLog = path.join(sandbox, 'npm.log');
	const tools = ['rustup', 'node'];
	if (cmake) tools.push('cmake');
	if (isWindows) {
		const batch = (name, lines) =>
			writeFileSync(path.join(binDir, `${name}.cmd`), ['@echo off', ...lines, ''].join('\r\n'));
		for (const tool of tools) batch(tool, ['exit /b 0']);
		batch('git', ['if "%1"=="rev-parse" cd', 'exit /b 0']);
		if (pnpm !== null) {
			batch('pnpm', pnpm === 'broken' ? [`echo ${pin}`, 'exit /b 1'] : [`echo ${pnpm}`]);
		}
		batch('pnpm-installed', [`echo ${pin}`]);
		batch('npm', [
			'echo %*>>"%TEST_NPM_LOG%"',
			...(installExit === 0 ? ['move /Y "%~dp0pnpm-installed.cmd" "%~dp0pnpm.cmd" >nul'] : []),
			`exit /b ${installExit}`
		]);
	} else {
		const shell = (name, lines) =>
			writeFileSync(path.join(binDir, name), ['#!/bin/sh', ...lines, ''].join('\n'), {
				mode: 0o755
			});
		tools.push(
			'brew',
			'xcode-select',
			'cc',
			'c++',
			'pkg-config',
			'patchelf',
			'xdg-open',
			'gcloud',
			'gh'
		);
		for (const tool of tools) shell(tool, ['exit 0']);
		shell('git', ['[ "$1" != rev-parse ] || pwd']);
		shell('uname', [`echo ${process.platform === 'darwin' ? 'Darwin' : 'Linux'}`]);
		const sed = spawnSync('/bin/bash', ['-c', 'command -v sed'], { encoding: 'utf8' });
		assert.equal(sed.status, 0);
		symlinkSync(sed.stdout.trim(), path.join(binDir, 'sed'));
		if (pnpm !== null)
			shell('pnpm', pnpm === 'broken' ? [`echo ${pin}`, 'exit 1'] : [`echo ${pnpm}`]);
		shell('pnpm-installed', [`echo ${pin}`]);
		shell('npm', [
			'echo "$*" >> "$TEST_NPM_LOG"',
			...(installExit === 0 ? ['/bin/mv "$TEST_BIN/pnpm-installed" "$TEST_BIN/pnpm"'] : []),
			`exit ${installExit}`
		]);
	}

	const env = { ...process.env, TEST_NPM_LOG: npmLog, TEST_BIN: binDir };
	for (const key of Object.keys(env)) {
		if (key.toLowerCase() === 'path') {
			delete env[key];
		}
	}
	if (isWindows) {
		const system32 = path.join(process.env.SystemRoot ?? 'C:\\Windows', 'System32');
		env.Path = `${binDir};${system32}`;
	} else {
		env.PATH = binDir;
	}

	const args = isWindows
		? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps1Path]
		: [shPath];
	if (ci) args.push(isWindows ? '-CI' : '--ci');

	const result = spawnSync(isWindows ? pwshBin : '/bin/bash', args, {
		cwd: repoDir,
		encoding: 'utf8',
		env
	});
	return {
		status: result.status,
		output: `${result.stdout}\n${result.stderr}`,
		installCommand: existsSync(npmLog) ? readFileSync(npmLog, 'utf8').trim() : null
	};
}

test('install_deps.ps1 treats missing winget as a warning and guards submodule updates', () => {
	assert.doesNotMatch(ps1Source, /Test-Tool\s+'winget'/);
	assert.match(ps1Source, /Write-Warn\s+'winget'/);
	for (const requiredTool of ['cmake', 'MSVC Build Tools', 'rustup', 'Node.js']) {
		assert.match(ps1Source, new RegExp(`Test-Tool\\s+'${requiredTool.replace('.', '\\.')}'`));
	}
	assert.match(ps1Source, /submodule status.*Where-Object\s*\{\s*\$_\s*-match\s*'\^-'\s*\}/);
});

const windowsReady = Boolean(pwshBin && hasMsvc());

test(
	'install_deps.ps1 -CI succeeds without winget when required tools are present and fails if cmake is missing',
	{ skip: !windowsReady },
	(t) => {
		const okRun = runInstallDeps(t);
		assert.equal(okRun.status, 0, okRun.output);
		assert.match(okRun.output, /\[WARN\]\s+winget/);
		assert.match(okRun.output, /all good\./);

		const missRun = runInstallDeps(t, { cmake: false });
		assert.equal(missRun.status, 1, missRun.output);
		assert.match(missRun.output, /\[WARN\]\s+winget/);
		assert.match(missRun.output, /1 missing: cmake/);
	}
);

const pnpmTestOptions = { skip: isWindows && !windowsReady };

test(
	'installs the pnpm 12 pin through npm when pnpm and Corepack are absent',
	pnpmTestOptions,
	(t) => {
		const verified = runInstallDeps(t, { ci: false, pnpm: null });
		assert.equal(verified.status, 1, verified.output);
		assert.match(verified.output, /npm(?:\.cmd)? install --global pnpm@12\.29\.0/);
		assert.equal(verified.installCommand, null);

		const installed = runInstallDeps(t, { pnpm: null });
		assert.equal(installed.status, 0, installed.output);
		assert.match(installed.output, /pnpm 12\.29\.0 \(installed\)/);
		assert.equal(installed.installCommand, 'install --global pnpm@12.29.0');

		const failed = runInstallDeps(t, { pnpm: null, installExit: 1 });
		assert.equal(failed.status, 1, failed.output);
		assert.match(failed.output, /1 missing: pnpm 12\.29\.0/);
	}
);

test('accepts matching pnpm 12 and preserves the check for older pins', pnpmTestOptions, (t) => {
	const correct = runInstallDeps(t);
	assert.equal(correct.status, 0, correct.output);
	assert.equal(correct.installCommand, null);

	const legacy = runInstallDeps(t, { pin: '10.26.1' });
	assert.equal(legacy.status, 0, legacy.output);
	assert.equal(legacy.installCommand, null);
});

test(
	'reports conflicting or broken pnpm 12 commands without installing over them',
	pnpmTestOptions,
	(t) => {
		for (const pnpm of ['10.26.1', 'broken']) {
			const conflict = runInstallDeps(t, { pnpm });
			assert.equal(conflict.status, 1, conflict.output);
			assert.match(conflict.output, /repair or replace the existing pnpm on PATH/);
			assert.equal(conflict.installCommand, null);
		}
	}
);
