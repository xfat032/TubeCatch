const { spawn } = require('node:child_process');

class ProcessRunner {
  constructor(logger) {
    this.logger = logger;
    this.processes = new Map();
  }

  run({ id, executable, args, cwd, onStdout, onStderr }) {
    return new Promise((resolve, reject) => {
      this.logger.write(`[Process] start id=${id} executable=${executable} args=${JSON.stringify(this.redactedArgs(args))}`);
      const child = spawn(executable, args, {
        cwd,
        windowsHide: true,
        stdio: ['ignore', 'pipe', 'pipe']
      });
      this.processes.set(id, child);
      let stdout = '';
      let stderr = '';

      const consume = (kind, chunk, callback) => {
        const value = chunk.toString('utf8');
        if (kind === 'stdout') stdout += value;
        else stderr += value;
        callback?.(value);
      };

      child.stdout.on('data', (chunk) => consume('stdout', chunk, onStdout));
      child.stderr.on('data', (chunk) => consume('stderr', chunk, onStderr));
      child.once('error', (error) => {
        this.processes.delete(id);
        this.logger.write(`[Process] spawn-error id=${id} error=${error.message}`);
        reject(error);
      });
      child.once('close', (code, signal) => {
        this.processes.delete(id);
        this.logger.write(`[Process] end id=${id} exitCode=${code} signal=${signal || '-'}`);
        resolve({ code, signal, stdout, stderr });
      });
    });
  }

  cancel(id) {
    const child = this.processes.get(id);
    if (!child) return false;
    this.logger.write(`[Process] cancel id=${id} pid=${child.pid}`);
    if (process.platform === 'win32') {
      const killer = spawn('taskkill', ['/pid', String(child.pid), '/t', '/f'], { windowsHide: true });
      killer.unref();
    } else {
      child.kill('SIGTERM');
    }
    return true;
  }

  cancelAll() {
    for (const id of [...this.processes.keys()]) this.cancel(id);
  }

  redactedArgs(args) {
    const result = [...args];
    for (let index = 0; index < result.length - 1; index += 1) {
      if (result[index] === '--cookies') result[index + 1] = '[redacted-cookies-path]';
    }
    return result;
  }
}

module.exports = { ProcessRunner };
