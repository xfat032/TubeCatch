const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('tubeCatch', {
  getInitialState: () => ipcRenderer.invoke('app:get-initial-state'),
  search: (request) => ipcRenderer.invoke('search:start', request),
  cancelSearch: (requestId) => ipcRenderer.invoke('search:cancel', requestId),
  resolveLinks: (request) => ipcRenderer.invoke('search:resolve-links', request),
  enqueue: (payload) => ipcRenderer.invoke('downloads:enqueue', payload),
  cancelTask: (taskId) => ipcRenderer.invoke('downloads:cancel', taskId),
  cancelAll: () => ipcRenderer.invoke('downloads:cancel-all'),
  deleteTasks: (taskIds) => ipcRenderer.invoke('downloads:delete', taskIds),
  retryTask: (taskId) => ipcRenderer.invoke('downloads:retry', taskId),
  chooseDownloadRoot: () => ipcRenderer.invoke('settings:choose-download-root'),
  resetDownloadRoot: () => ipcRenderer.invoke('settings:reset-download-root'),
  openFolder: (folderPath) => ipcRenderer.invoke('shell:open-folder', folderPath),
  importBrowserCookies: (browser) => ipcRenderer.invoke('auth:import-browser-cookies', browser),
  clearCookies: () => ipcRenderer.invoke('auth:clear-cookies'),
  importBilibiliBrowserCookies: (browser) => ipcRenderer.invoke('auth:import-bilibili-cookies', browser),
  clearBilibiliCookies: () => ipcRenderer.invoke('auth:clear-bilibili-cookies'),
  refreshHealth: () => ipcRenderer.invoke('tools:refresh'),
  onState: (callback) => {
    const listener = (_event, state) => callback(state);
    ipcRenderer.on('state:changed', listener);
    return () => ipcRenderer.removeListener('state:changed', listener);
  }
});
