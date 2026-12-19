const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');

const DEFAULT_STATE = {
  version: 1,
  settings: {
    downloadRoot: path.join(os.homedir(), 'Downloads', 'TubeCatchDownloads'),
    youtubeCookiesPath: null,
    youtubeCookiesBrowser: null,
    bilibiliCookiesPath: null,
    bilibiliCookiesBrowser: null,
    bilibiliSearchCooldownUntil: 0,
    bilibiliSearchBlockCount: 0
  },
  tasks: []
};

class StateStore {
  constructor(filePath) {
    this.filePath = filePath;
    this.state = this.load();
  }

  load() {
    try {
      const parsed = JSON.parse(fs.readFileSync(this.filePath, 'utf8'));
      return {
        version: 1,
        settings: { ...DEFAULT_STATE.settings, ...(parsed.settings || {}) },
        tasks: Array.isArray(parsed.tasks) ? parsed.tasks : []
      };
    } catch {
      return structuredClone(DEFAULT_STATE);
    }
  }

  save() {
    fs.mkdirSync(path.dirname(this.filePath), { recursive: true });
    const temporary = `${this.filePath}.tmp`;
    fs.writeFileSync(temporary, JSON.stringify(this.state, null, 2));
    fs.renameSync(temporary, this.filePath);
  }
}

module.exports = { StateStore };
