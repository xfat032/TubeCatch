const fs = require('node:fs');
const path = require('node:path');

class Logger {
  constructor(logDirectory) {
    fs.mkdirSync(logDirectory, { recursive: true });
    this.filePath = path.join(logDirectory, 'TubeCatch.log');
  }

  write(message) {
    const line = `${new Date().toISOString()} ${String(message).replace(/[\r\n]+$/g, '')}\n`;
    fs.appendFile(this.filePath, line, () => {});
  }
}

module.exports = { Logger };
